# Firestore settings sync permission fix

## Observed failure

On 2026-11-24, tenant startup sync failed with `permission-denied` while querying:

`tenants/Market-001/settings`

The sync pull implementation fetched the entire `settings` collection and only skipped the protected `app_control` document after the query returned. Firestore Security Rules are authorization checks, not result filters. A broad collection query that could include a specially protected document may therefore be rejected before client-side filtering runs.

## Change

`FirestoreSyncPull.download` now adds a document-ID inequality filter to the settings query:

`where(FieldPath.documentId, isNotEqualTo: 'app_control')`

The protected control document remains excluded from downloaded tenant settings and continues to be handled by its dedicated access-check path. No Firestore permissions were broadened and no tenant isolation checks were changed.

## Verification required

Run the full CI workflow (Dart analysis, Flutter tests, Debug APK, Release APK and ZIP packaging), then install the new artifact and retry tenant startup sync for `Market-001`. The change is not considered verified until both CI and the real authenticated sync succeed.
