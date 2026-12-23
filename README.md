# H360 | Integrated source

Use the **finalized** branch for continued development. It combines the Flutter app, Rust Lambda API, notification worker, Android startup fix and duplicate meal protection. It is a staging candidate. Keep the current deployment separate until the paired client and API pass staging validation.

## What changed

- The login page can render before notifications or preferences finish loading. Android preserves the notification icon during resource shrinking.
- Only a newly recorded scan displays a success tick. Two scanners using the same counter and student ID can record one meal. Subsequent attempts return HTTP 409 and ALREADY_SCANNED. The student's two-minute receipt is display-only.
- The API issues signed, short-lived tokens. Foreground polling runs less often. A separate worker sends private scan refresh hints after the database write.
- Account migration and production eligibility checks are pending. The existing login compares a stored password directly. Use synthetic accounts only. A single counter ID defines the current deduplication scope.

## Local checks

From the repository root with Flutter, Rust, Python 3 and Node.js 18+ installed, run the following commands. The final check uses a temporary copy and a loopback DynamoDB simulator on port 18765. Run Cargo tests first to populate the dependency cache.

```sh
flutter pub get
dart analyze lib test
flutter test --concurrency=1
(cd backend && cargo test --locked)
(cd backend/notifications && python3 -m unittest)
bash backend/qa/run.sh
```

The deployed workbook check requires a two-student QA_REPORT workbook. The synthetic suite separately checks 18,000 report rows, synchronization and 18,000 distinct scan requests at up to 100 concurrent operations. These are local tests. They cannot establish AWS capacity or end-to-end delivery latency.

## Android staging build

Use a separate Firebase configuration at `android/app/google-services.json`. Keep it out of Git. Set H360_API and H360_CDN to the paired staging HTTPS origins without trailing slashes. Do not place signing secrets in the app. The current release build uses a development signing key.

```sh
flutter build apk --release --dart-define=H360_API="$H360_API" --dart-define=H360_CDN="$H360_CDN"
```

### Offline preview

The separate Android preview uses lib/preview.dart. It presents the student ticket widget with a simulated counter and scan. It does not issue valid credentials. Build from the Android directory using Gradle with -Ppreview=true -Ptarget=lib/preview.dart :app:assembleRelease after Flutter dependency setup. The preview manifest removes Internet access. For the normal app configure a separate test Firebase project and HTTPS origins via H360_API and H360_CDN Dart defines without trailing slashes. Never send signing keys to Flutter. Release signing for a public store is pending.

### Isolated staging checklist

1. Use a separate AWS environment and test Firebase project. Provision fresh tables and buckets. Never reuse production names. Configure TABLE_NAME, COUNTERS_TABLE, SCANS_TABLE, BUCKET_NAME, REPORTS_BUCKET and optionally OBJECT_PREFIX and CLOUDFRONT_DISTRIBUTION_ID. Preserve the existing schemas. Use DynamoDB on-demand, enable NEW_IMAGE on the scans stream and keep redemption records for the report retention period.
2. Configure distinct random server secrets of at least 32 bytes for SESSION_SECRET and QR_HMAC_SECRET. Scope each function role to staging. Set FIREBASE_PROJECT_ID, FIREBASE_CLIENT_EMAIL and FIREBASE_PRIVATE_KEY for general announcements. Omit ADMIN_SECRET unless a separate privileged service requires it. The staging login requires explicit role and hostel_id on each synthetic USER#id / PROFILE row. A student role currently assumes eligibility for that hostel. Validate against the approved roster before launch. Sessions last one hour in memory. Sign in again after expiry or restart.
3. Build and validate backend/notifications.yaml with AWS SAM before deploying. Supply staging stream and Secrets Manager service-account JSON ARNs. Set DEVICES_TABLE on the API from the stack output and grant it PutItem on that table. The worker uses the last registered device, sends a refresh hint and expires registrations with the session. Configure an alarm recipient, test retries, and monitor stream lag and failed batches. Device tokens and credentials must not be logged.
4. Deploy only paired staging builds. Restrict the API to the test environment. Gate traffic with request throttling, per-user limits and budget alerts before any load exercise. Test the report path separately. Counter close still builds Excel in memory. Observe memory, timeouts and retries before choosing a job queue or sharding. Sharding requires coordinated report and deduplication changes.
5. Use synthetic fixtures. Exercise two staff devices accepting the same QR, closed counters, cross-hostel access, report reconciliation, missed pushes, network loss, token expiry and clock skew. Check that one redemption succeeds and the second cannot change the original meal. Confirm staff and student UI, including re-login. Compare CloudFront requests with Lambda calls separately.
6. Ramp authorized staging loads gradually. Stop on errors, duplicate acceptance or budget alarms. Check Lambda concurrent executions, throttles, duration and errors, DynamoDB read/write throttles and transaction conflicts, worker age and dead letters. The 18,000-user target remains unverified. At 18,000 visible active QR screens, timer intervals imply about 600 CDN checks/s, 900 scan checks/s and 640–720 QR renewals/s before jitter, first opens, scans and pushes. These are estimates, not throughput measurements.

### Rollback

The baseline is commit 2d2ef132f38ba724001d731a21c713e9491da36a on backup/current-stable. For the offline demo uninstall only com.example.hostel_finalized.preview. No production rollback is necessary. To abandon the experiment close the draft PR and keep main unchanged. If staging was deployed later, disable its event source, stop test traffic and switch back to the previously recorded client and Lambda versions together. Preserve records and reconcile test scans. Git cannot recover cloud state, credentials or records. Before any production cutover take verified snapshots, record deployment versions and test restore in isolation.
