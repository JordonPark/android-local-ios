# Android Local for iOS

UTM SE v4.7.5 기반의 iPhone 실기기 테스트용 프로젝트입니다. 앱을 설치한 뒤 첫 실행에서 **Android 다운로드 및 실행**을 누르면 Android-x86 9.0-r2 이미지 약 760 MB를 내려받고 SHA-256을 검증합니다. 이후에는 저장된 이미지로 기기에서 실행하며 게스트 네트워크 어댑터는 꺼져 있습니다. Android ISO는 앱 번들과 이 저장소에 포함하지 않습니다.

첫 실행에는 다운로드와 부팅 시간이 걸립니다. 백그라운드 상태 저장을 완료한 경우 다음 실행에서 직전 화면을 복원하도록 구성했습니다. 라이브 모드에서 변경한 데이터는 새로 부팅하면 유지되지 않습니다. iPhone의 홈 화면 표시, 터치, 상태 복원은 실기기 검증이 필요합니다. 아이폰 카메라 연결은 구현하지 않았습니다.

## GitHub Actions와 TestFlight

- `main`에 푸시하면 macOS에서 iOS 아카이브를 빌드하고 Android ISO가 번들에 없는지 검사합니다.
- TestFlight에 올리려면 App Store Connect에 이 앱의 별도 레코드를 준비하고 GitHub의 **Settings → Secrets and variables → Actions**에 아래 값을 설정합니다. 앱 레코드와 `ANDROID_BUNDLE_ID`가 일치해야 합니다.

| 종류 | 이름 | 값 |
|---|---|---|
| Variable | `ANDROID_BUNDLE_ID` | Android Local 앱 전용 Bundle ID |
| Variable | `APPLE_TEAM_ID` | Apple Developer Team ID |
| Variable | `ASC_KEY_ID` | App Store Connect 팀 API 키 ID |
| Variable | `ASC_ISSUER_ID` | App Store Connect 발급자 ID |
| Secret | `ASC_PRIVATE_KEY` | 팀 API 키 `.p8` 파일 내용 |

설정한 후 **Actions → Android Local iOS → Run workflow**에서 `upload_to_testflight`를 선택합니다. Apple이 빌드를 처리하면 TestFlight 내부 테스트에서 사용할 수 있습니다. [Apple 빌드 업로드 가이드](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)

## Mac에서 개발 빌드

1. Python 3.11 이상에서 `python3 -m pip install pycdlib==1.22.0`과 `python3 scripts/fetch_android_guest.py`를 실행해 커널과 초기 램디스크를 준비합니다.
2. [UTM iOS 빌드 안내](Documentation/iOSDevelopment.md)에 따라 `ios-tci-arm64` sysroot를 준비합니다.
3. `CodeSigning.xcconfig.sample`을 `CodeSigning.xcconfig`로 복사하고 `DEVELOPMENT_TEAM`과 고유한 `PRODUCT_BUNDLE_PREFIX`를 설정합니다. 앱의 식별자는 `<prefix>.AndroidLocal`입니다.
4. Xcode의 `iOS-SE` 스킴에서 iPhone을 대상으로 실행합니다. 이미지를 받은 뒤 앱을 종료하고 비행기 모드에서 다시 열어 Android 화면과 입력을 확인합니다.

## 업스트림과 이미지 출처

- [UTM v4.7.5 소스](https://github.com/utmapp/UTM/tree/v4.7.5) · [QEMU 라이선스](https://github.com/qemu/qemu/blob/master/LICENSE)
- [Android-x86 9.0-r2 이미지와 소스 안내](https://www.android-x86.org/releases/releasenote-9-0-r2.html)
- Apple 심사 지침은 PC 에뮬레이터의 게임 다운로드를 별도로 다룹니다. Android OS 다운로드에 대한 별도 승인은 확인하지 않았습니다. [Apple 앱 심사 가이드라인](https://developer.apple.com/app-store/review/guidelines/)
