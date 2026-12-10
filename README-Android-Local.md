# Android Local 1.0

**Android 시작**을 누르면 Android-x86 9.0 홈 화면이 열립니다. 앱 서랍에서 **Local Demo**를 열고 **Tap to test**를 눌러 터치 입력을 확인할 수 있습니다. Android와 데모는 인터넷 연결 없이 실행하도록 구성했습니다.

Android Local은 기존 UTM SE의 QEMU TCI 인터프리터를 사용합니다. iOS에서 JIT와 하드웨어 가상화가 필요하지 않습니다. 게스트 이미지에 데모 APK를 사전 설치하며, 가져오기 UI, 게스트 네트워크, Google Play 서비스 및 Google Play 스토어는 첫 버전에서 제외합니다.

## Mac에서 빌드

1. Xcode 26, JDK 17, Python 3.11 이상과 Android SDK를 준비합니다. `sdkmanager "platforms;android-35" "build-tools;34.0.0"`를 실행하고 `ANDROID_SDK_ROOT`를 SDK 위치로 설정합니다.
2. `brew install squashfs e2fsprogs` 후 e2fsprogs의 `bin`과 `sbin`을 PATH에 추가합니다. `python3 -m pip install pycdlib==1.22.0`을 실행합니다.
3. `python3 scripts/fetch_android_guest.py`를 실행합니다. 이 스크립트는 빌드 시 원본 ISO를 받아 SHA-256을 확인하고, 데모 APK를 빌드해 게스트에 설치합니다. `AndroidGuest`의 생성된 ISO, 커널, 초기 램디스크는 Xcode 리소스로 들어갑니다.
4. [UTM iOS 빌드 안내](Documentation/iOSDevelopment.md)에 따라 `ios-tci-arm64` sysroot를 준비합니다. Xcode에서 `UTM.xcodeproj`의 **iOS-SE** 스킴을 선택합니다. 서명에는 개발팀과 고유한 앱 Bundle ID를 사용합니다.

## 실기기 확인

1. 서명된 빌드를 iPhone에 설치한 뒤 비행기 모드를 켭니다.
2. **Android 시작**을 누르고 홈 화면이 나타나는지 확인합니다. 첫 부팅 시간과 기기 모델, iOS 버전을 기록합니다.
3. 앱 서랍의 **Local Demo**를 엽니다. Android 버전이 표시되고 **Tap to test**를 누를 때 카운터가 증가하는지 확인합니다.
4. 앱 종료와 재실행, 세로와 가로 화면, 낮은 저장 공간과 메모리에서 실행을 확인합니다.

## App Review 메모 초안

> Android Local boots a bundled Android-x86 guest using a software CPU interpreter on the iPhone. Boot runs offline and requires no iOS JIT or hypervisor support. To review the app, turn on Airplane Mode, tap “Android 시작” (Start Android), and wait for the Android launcher. Open the app drawer, select “Local Demo,” and tap “Tap to test.” The counter should increase.

첫 심사 전에 배포 바이너리와 게스트에 포함된 구성 요소의 재배포 조건 및 해당 소스 제공 방법을 확인합니다. 앱 번들 안에서 실행되는 OS와 데모의 범위는 심사 메모에 공개합니다. [Apple 앱 심사 지침 2.1, 2.5.2, 4.7 및 5.2](https://developer.apple.com/app-store/review/guidelines/)

## GitHub Actions와 TestFlight

`main` 빌드는 macOS에서 서명 없는 아카이브를 만들고, 앱에 포함된 게스트 이미지와 Info.plist를 검사합니다. 내부 TestFlight 업로드는 **Actions → Android Local iOS → Run workflow**에서 `upload_to_testflight`를 명시적으로 선택한 경우에 실행합니다.

리포지터리 변수 `ANDROID_BUNDLE_ID`, `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`와 시크릿 `ASC_PRIVATE_KEY`가 필요합니다. App Store Connect의 앱 레코드와 Bundle ID가 일치해야 합니다. [Apple 빌드 업로드 가이드](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)

## 소스

- [UTM v4.7.5](https://github.com/utmapp/UTM/tree/v4.7.5) 및 [QEMU 소스와 라이선스](https://github.com/qemu/qemu)
- [Android-x86 9.0-r2 릴리스 및 소스 안내](https://www.android-x86.org/releases/releasenote-9-0-r2.html)
