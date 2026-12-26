# hostel_finalized

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## H360 local setup

Supply your Firebase Android configuration at `android/app/google-services.json`.
Set `QR_HMAC_SECRET` in the backend environment and pass the same value to
Flutter with `--dart-define=QR_HMAC_SECRET="$QR_HMAC_SECRET"`. A key bundled
in a client can be extracted. Keep production signing on a trusted server.

Run the widget tests with a disposable key.

```sh
flutter test --dart-define=QR_HMAC_SECRET=test-only
```
