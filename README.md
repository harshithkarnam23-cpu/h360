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

## H360 staging branch

This is a breaking, paired client/server experiment. Do not deploy against the current app, production student credentials or live infrastructure. Student authentication migration is pending. The existing login still compares a stored password directly. Use synthetic staging records only.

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
