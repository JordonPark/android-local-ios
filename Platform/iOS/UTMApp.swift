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

@MainActor
struct UTMApp: App {
    #if WITH_ANDROID_GUEST
    @State private var androidLaunchInProgress = false
    @State private var androidSessionRequested = false
    @State private var androidLaunchError: String?
    #endif
    #if WITH_ANDROID_GUEST
    @StateObject private var data = UTMData()
    #elseif WITH_REMOTE
    private let data: UTMRemoteData
    #else
    private let data: UTMData
    #endif

    #if WITH_ANDROID_GUEST
    init() {
        // Use UTM's absolute touch mode for Android's launcher.
        UserDefaults.standard.register(defaults: ["MouseTouchType": 2])
    }
    #else
    init() {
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
    #endif

    var body: some Scene {
        WindowGroup {
            #if WITH_ANDROID_GUEST
            UTMSingleWindowView(data: data) {
                androidSetupView
            }
            .onReceive(NotificationCenter.default.publisher(for: .vmSessionEnded)) { _ in
                androidSessionRequested = false
            }
            #else
            UTMSingleWindowView(data: data)
            #endif
        }
        #if !WITH_ANDROID_GUEST
        .commands {
            VMCommands()
        }
        #endif
    }
}

#if WITH_ANDROID_GUEST
extension UTMApp {
    private static let androidISOName = "android-local-guest.iso"

    private var androidSetupView: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Text("Android Local").font(.title.bold())
                if androidLaunchInProgress || androidSessionRequested {
                    ProgressView("Android 시작 준비 중")
                } else {
                    Text("Android 홈 화면이 열리면 앱 목록에서 Local Demo를 실행하세요. 첫 부팅에는 시간이 걸릴 수 있습니다.")
                        .foregroundStyle(.secondary)
                    if let androidLaunchError {
                        Text(androidLaunchError).foregroundStyle(.red)
                    }
                    Button("Android 시작") {
                        guard !androidLaunchInProgress else { return }
                        androidLaunchInProgress = true
                        Task { await startAndroid() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .multilineTextAlignment(.center)
            .padding(28)
        }
    }

    private func startAndroid() async {
        defer { androidLaunchInProgress = false }
        androidLaunchError = nil
        do {
            await data.listRefresh()
            let name = "Android Local Demo 1"
            if let existing = data.virtualMachines.first(where: {
                $0.isLoaded && !$0.isShortcut && $0.config?.information.name == name
            }) {
                data.run(vm: existing)
                androidSessionRequested = true
                return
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
                androidDrive(bundledResource(Self.androidISOName), type: .cd, interface: .ide),
                stateDrive
            ]
            let vm = try await data.create(config: config)
            data.run(vm: vm)
            androidSessionRequested = true
        } catch {
            androidLaunchError = "Android를 시작하지 못했습니다. \(error.localizedDescription)"
        }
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
