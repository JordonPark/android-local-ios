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
import os
#endif

@MainActor
struct UTMApp: App {
    #if WITH_ANDROID_GUEST
    @State private var androidAutoLaunchAttempted = false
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
            .task {
                guard !androidAutoLaunchAttempted else { return }
                androidAutoLaunchAttempted = true
                await startAndroid()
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
    private static let androidHomeStateName = "android-home.state"
    private static let androidTarget = QEMUTarget_i386.pc_q35_10_0
    private static let androidVMMemoryMiB = 1024
    private static let androidTranslationCacheMiB = 64

    private var androidSetupView: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Text("Android Local").font(.title.bold())
                if !androidAutoLaunchAttempted || androidLaunchInProgress || androidSessionRequested {
                    ProgressView("Android 홈 화면 여는 중")
                } else {
                    if let androidLaunchError {
                        Text(androidLaunchError).foregroundStyle(.red)
                    }
                    Button("다시 열기") {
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
        guard !androidLaunchInProgress, !androidSessionRequested else { return }
        androidLaunchInProgress = true
        defer { androidLaunchInProgress = false }
        androidLaunchError = nil
        do {
            let availableMemoryMiB = os_proc_available_memory() / 1_048_576
            let minimumMemoryMiB = Self.androidVMMemoryMiB + Self.androidTranslationCacheMiB + 256
            guard availableMemoryMiB == 0 || availableMemoryMiB >= minimumMemoryMiB else {
                androidLaunchError = "Android를 시작할 메모리가 부족합니다. 다른 앱을 정리한 뒤 다시 시도하세요."
                return
            }
            let homeState = try bundledResource(Self.androidHomeStateName)
            let drives = try [
                androidDrive(bundledResource("kernel"), type: .linuxKernel),
                androidDrive(bundledResource("initrd.img"), type: .linuxInitrd),
                androidDrive(bundledResource(Self.androidISOName), type: .cd, interface: .ide, id: "android")
            ]
            await data.listRefresh()
            let name = "Android Local Offline"
            let vm: VMData
            if let existing = data.virtualMachines.first(where: {
                $0.isLoaded && !$0.isShortcut && $0.config?.information.name == name
            }) {
                vm = existing
            } else {
                let config = UTMQemuConfiguration()
                config.information.name = name
                configureAndroid(config)
                vm = try await data.create(config: config)
            }
            guard let config = vm.config as? UTMQemuConfiguration else {
                throw VMDataError.virtualMachineNotLoaded
            }
            // Apply the current checkpoint's hardware to both new and existing installations.
            configureAndroid(config)
            config.drives = drives
            config.androidHomeStateURL = homeState
            androidSessionRequested = true
            data.run(vm: vm, options: .bootDisposibleMode)
        } catch {
            androidLaunchError = "Android 홈 화면을 열지 못했습니다. \(error.localizedDescription)"
        }
    }

    private func configureAndroid(_ config: UTMQemuConfiguration) {
        config.system.architecture = .i386
        config.system.target = Self.androidTarget
        config.reset(forArchitecture: .i386, target: Self.androidTarget)
        config.system.cpu = QEMUCPU_i386.Nehalem
        config.system.cpuFlagsRemove = [QEMUCPUFlag_i386.lm]
        config.system.memorySize = Self.androidVMMemoryMiB
        config.system.jitCacheSize = Self.androidTranslationCacheMiB
        config.system.cpuCount = 1
        config.qemu.hasUefiBoot = false
        config.qemu.hasHypervisor = false
        config.qemu.hasRNGDevice = false
        // Keep the graphics adapter and guest mode matched to the bundled checkpoint.
        config.qemu.additionalArguments = [
            QEMUArgument("-global"),
            QEMUArgument("VGA.xres=600"),
            QEMUArgument("-global"),
            QEMUArgument("VGA.yres=1200"),
            QEMUArgument("-serial"),
            QEMUArgument("null"),
            QEMUArgument("-append"),
            QEMUArgument(#""root=/dev/ram0 vmalloc=192M quiet SETUPWIZARD=0 SRC= DATA= console=ttyS0 tsc=unstable clocksource=acpi_pm nolapic_timer nohz=off highres=off video=Virtual-1:600x1200""#)
        ]
        config.serials = []
        config.networks = []
        config.sound = []
        config.sharing = .init()

        var display = UTMQemuConfigurationDisplay()
        display.hardware = QEMUDisplayDevice_i386.VGA
        display.isDynamicResolution = false
        config.displays = [display]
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
        interface: QEMUDriveInterface = .none,
        id: String = UUID().uuidString
    ) -> UTMQemuConfigurationDrive {
        var drive = UTMQemuConfigurationDrive(id: id)
        drive.imageURL = url
        drive.imageType = type
        drive.interface = interface
        drive.isReadOnly = true
        drive.isRawImage = true
        return drive
    }
}
#endif
