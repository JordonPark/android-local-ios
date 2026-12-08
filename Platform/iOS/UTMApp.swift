//
// Copyright © 2022 osy. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//

import SwiftUI
import AppIntents
#if WITH_ANDROID_GUEST
import CryptoKit
#endif

struct UTMApp: App {
    #if WITH_ANDROID_GUEST
    @State private var androidLaunchInProgress = true
    @State private var androidSessionRequested = false
    @State private var androidLaunchError: String?
    #endif
    #if WITH_REMOTE
    private let data: UTMRemoteData
    #else
    private let data: UTMData
    #endif

    init() {
        #if WITH_ANDROID_GUEST
        UserDefaults.standard.register(defaults: ["AutosaveBackground": true])
        #endif
        #if WITH_REMOTE
        let data = UTMRemoteData()
        #else
        let data = UTMData()
        #endif
        self.data = data
        if #available(iOS 16, *) {
            AppDependencyManager.shared.add(dependency: data)
        }
    }

    var body: some Scene {
        WindowGroup {
            #if WITH_ANDROID_GUEST
            ZStack {
                UTMSingleWindowView(data: data)
                if !androidSessionRequested {
                    androidSetupView
                }
            }
            .task {
                guard !androidSessionRequested else { return }
                await startAndroid(downloadIfNeeded: false)
            }
            #else
            UTMSingleWindowView(data: data)
            #endif
        }.commands {
            VMCommands()
        }
    }
}

#if WITH_ANDROID_GUEST
extension UTMApp {
    private static let androidISOName = "android-x86-9.0-r2.iso"
    private static let androidISOURL = URL(string: "https://downloads.sourceforge.net/project/android-x86/Release%209.0/android-x86-9.0-r2.iso")!
    private static let androidISOHash = "91cedb534ba095a0c9b3eceede4147967fd27beea9bba640776f787dc3555021"

    private var androidSetupView: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Text("Android Local").font(.title.bold())
                if androidLaunchInProgress {
                    ProgressView("Android 준비 중")
                } else {
                    Text("처음 한 번 Android 이미지를 다운로드합니다. 다운로드 후에는 오프라인으로 실행할 수 있습니다.")
                        .foregroundStyle(.secondary)
                    if let androidLaunchError {
                        Text(androidLaunchError).foregroundStyle(.red)
                    }
                    Button("Android 다운로드 및 실행 · 약 760 MB") {
                        androidLaunchInProgress = true
                        Task { await startAndroid(downloadIfNeeded: true) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .multilineTextAlignment(.center)
            .padding(28)
        }
    }

    @MainActor
    private func startAndroid(downloadIfNeeded: Bool) async {
        defer { androidLaunchInProgress = false }
        androidLaunchError = nil
        do {
            await data.listRefresh()
            let name = "Android 9 Local"
            if let existing = data.virtualMachines.first(where: {
                $0.isLoaded && !$0.isShortcut && $0.config?.information.name == name
            }) {
                data.run(vm: existing)
                androidSessionRequested = true
                return
            }

            let manager = FileManager.default
            let support = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                          appropriateFor: nil, create: true)
            let iso = support.appendingPathComponent(Self.androidISOName)
            if !manager.fileExists(atPath: iso.path) {
                guard downloadIfNeeded else { return }
                try await downloadAndroidISO(to: iso)
            }

            let config = UTMQemuConfiguration()
            config.information.name = name
            config.system.architecture = .i386
            config.system.target = QEMUTarget_i386.q35
            config.reset(forArchitecture: .i386, target: QEMUTarget_i386.q35)
            config.system.cpu = QEMUCPU_i386.max
            config.system.memorySize = 1536
            config.system.cpuCount = 1
            config.qemu.hasUefiBoot = false
            config.qemu.hasHypervisor = false
            config.qemu.additionalArguments = [
                QEMUArgument("-append"),
                QEMUArgument(#""root=/dev/ram0 vmalloc=192M quiet SETUPWIZARD=0 SRC= DATA=""#)
            ]
            config.networks = []
            config.sound = []
            config.sharing = .init()

            var display = UTMQemuConfigurationDisplay()
            display.hardware = QEMUDisplayDevice_i386.VGA
            display.isDynamicResolution = false
            config.displays = [display]
            // QEMU stores the suspended VM state in a writable QCOW2 drive.
            var stateDrive = UTMQemuConfigurationDrive()
            stateDrive.imageType = .disk
            stateDrive.interface = .virtio
            stateDrive.sizeMib = 64
            config.drives = try [
                androidDrive(bundledResource("kernel"), type: .linuxKernel),
                androidDrive(bundledResource("initrd.img"), type: .linuxInitrd),
                androidDrive(iso, type: .cd, interface: .ide),
                stateDrive
            ]
            let vm = try await data.create(config: config)
            try? manager.removeItem(at: iso)
            data.run(vm: vm)
            androidSessionRequested = true
        } catch {
            androidLaunchError = "Android를 시작하지 못했습니다. \(error.localizedDescription)"
        }
    }

    private func downloadAndroidISO(to destination: URL) async throws {
        let (download, response) = try await URLSession.shared.download(from: Self.androidISOURL)
        defer { try? FileManager.default.removeItem(at: download) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https" else {
            throw URLError(.badServerResponse)
        }
        let expected = Self.androidISOHash
        try await Task.detached(priority: .utility) {
            let file = try FileHandle(forReadingFrom: download)
            defer { try? file.close() }
            var checksum = SHA256()
            while let chunk = try file.read(upToCount: 1_048_576), !chunk.isEmpty {
                checksum.update(data: chunk)
            }
            let actual = checksum.finalize().map { String(format: "%02x", $0) }.joined()
            guard actual == expected else { throw URLError(.cannotDecodeContentData) }
            try FileManager.default.moveItem(at: download, to: destination)
        }.value
    }

    private func bundledResource(_ filename: String) throws -> URL {
        guard let root = Bundle.main.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        let url = root.appendingPathComponent(filename)
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        return url
    }

    private func androidDrive(
        _ url: URL,
        type: QEMUDriveImageType,
        interface: QEMUDriveInterface = .none
    ) -> UTMQemuConfigurationDrive {
        var drive = UTMQemuConfigurationDrive()
        drive.imageURL = url
        drive.imageType = type
        drive.interface = interface
        drive.isReadOnly = true
        drive.isRawImage = true
        return drive
    }
}
#endif
