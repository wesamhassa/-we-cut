# WE CUT 3.0.0 — commercial Google Play preparation (2026-12-22)

Owner selection: commercial paid/monetized distribution worldwide through Google Play;
annual distribution units unknown. The owner has no Play developer account yet.
This is a technical readiness plan, not permission to distribute or a legal opinion.
No payment, license acceptance, signing-key transfer, public release, or main merge.
No APK/AAB uploads during the technical evidence build.

## Previous evidence
- Physical Infinix X6728: 300 s 4K manual and auto/fallback, watermark and
  cancellation PASS (tested source 7c13fbd57bf4731368af4384fc76df98862f28e9).
- Release evidence run 50957714704: target API 36 for all three splits, 16 KiB
  64-bit checks, pinned lock, ARM64 compact APK 38,340,179 bytes. The original
  release certificate was verified in signing rehearsal run 50959577986.
- Candidate AAR com.antonkarpenko:ffmpeg-kit-full:2.3.0 and 41 native third-party
  source origins verified. Complete corresponding source, static-link compatibility,
  relinking, and patent review remain open.

## Store-specific technical plan
- New Play apps require an AAB. Test a local AAB on this isolated branch only,
  using the same pinned Flutter 3.50.3, dependency lock, candidate media engine
  and notices. Provisional Play versionCode 4204 is greater than the previously
  tested ABI-offset codes (1203, 2203, 4203); before upload verify Play Console
  history and all actually distributed builds. VersionName stays 3.0.0;
  applicationId stays com.wecut.we_cut. The AAB is not the ARM64 APK size.
- Set WE_CUT_GOOGLE_PLAY=true for the Play flavor. The existing "check update"
  item now opens the Google Play listing for the same package instead of directing
  the user to a manually downloaded GitHub APK. The sideload build's update route
  is unchanged. The Play listing does not exist until the developer has registered
  the app. No actual update is claimed until a signed Play test verifies it.
- AAB structure, bundletool 16 KiB page alignment, generated universal test APK,
  package, version code, manifest, and native library inventory are checked.
  The Dart app binary may differ because of the explicit Play channel and authorized-link policy; all
  other native library changes must be investigated instead of waived.
  The test APK uses a disposable signing key, not any production secret.
  Play may generate different split APK sizes. Verify signed Play splits on device.
- Original certificate SHA-256 2e51204497ade7e7c61221464e3746ab67edc1c3eade58da31477a31a585921c.
  For update continuity choose the existing app-signing key option before
  distributing through Play; do not accept a Google-generated replacement key
  without verifying migration consequences. Obtain the separate Play upload key
  according to the actual console setup. Never email or disclose the keystore.
- The production guard requires actual reviewed inventory and documentary
  evidence for each check, registered developer account, and specific owner
  authorization. A successful report-only run is not production approval.
  No production signing / publish workflow is enabled at this stage.

## Remaining store-policy work (not approved)
1. Existing account flow supports Supabase OTP/OAuth and local sign-out but
   no evident account-deletion action in account_screen.dart. Read-only live
   database metadata confirms all three WE CUT public tables have RLS enabled,
   with transcript/device/command ownership FKs cascading on auth.user deletion.
   This is the shared WE CUT STUDIO identity, not an Android-only account.
   No user rows or data were read or modified. Implement a
   verified, authenticated deletion-request path in app and via external URL;
   audit actual backend records, RLS, transcripts/remote commands, storage,
   cloud services, and retention; do not delete existing accounts during testing.
   Test against isolated disposable test accounts only.
2. Publish a factual public privacy-policy page, link it inside the app and
   in Play Console, and complete Data safety declarations based on verified
   flows. The app sends account email/auth and can upload audio to a
   user-configured transcription endpoint; must not declare "no data collected"
   without auditing actual services. Review local files, permissions, logs,
   optional cloud processing, retention, security, and deletion.
3. The owner explicitly approved direct authorized files in the Play flavor.
   Implemented compile-time Play-only restriction: require user confirmation,
   accept HTTPS direct video responses, reject known YouTube, Pinterest, and
   Google Flow extraction hosts before requests and at each redirect, and skip
   page scraping / YouTube extractor paths. The sideload flavor is unchanged.
   The confirmation and host restriction do not establish actual provider or
   copyright rights; keep review pending and test on signed Play device builds.
   Provider-official downloads can be imported from the filesystem afterward.
4. Resolve commercial patent rights by exact distribution and functionality.
   Seek current written AVC/H.264 guidance (Via LA) and HEVC/H.265 guidance
   (Access Advance, including VCL Advance where relevant); qualified reviewer
   also assesses AAC/other codecs, relevant territories, software/device
   coverage and any other applicable patent holders. No fee or mandatory
   license is asserted without review. FFmpeg LGPL and third-party license
   compliance is separate: deliver reviewed corresponding source and applicable
   build/relink conditions and notices.
5. Owner must create Play Console account, pay the one-time registration fee
   personally if choosing to continue (current official guidance USD 25),
   verify identity/device and complete store and payments setup. New personal
   accounts normally require 12 continuously opted-in closed testers for at
   least 14 days before applying for production access. Confirm account type
   and requirements in Play Console. No account or payment was made here.
6. After these steps, reproduce the reviewed release, sign with the proper
   keys, check continuity, rerun impacted regression and physical upgrade
   tests and upload only the final approved AAB. The separately signed APK
   for direct install, if desired, must match the original key and have
   an appropriate versionCode. Do not uninstall to work around a mismatch.

## Official references
- https://developer.android.com/guide/app-bundle
- https://developer.android.com/google/play/requirements/target-sdk
- https://developer.android.com/guide/practices/page-sizes
- https://support.google.com/googleplay/android-developer/answer/9842756
- https://support.google.com/googleplay/android-developer/answer/6112435
- https://support.google.com/googleplay/android-developer/answer/14151465
- https://support.google.com/googleplay/android-developer/answer/10144311
- https://support.google.com/googleplay/android-developer/answer/13327111
- https://support.google.com/googleplay/android-developer/answer/10787469
- https://support.google.com/googleplay/android-developer/answer/16559646
- https://support.google.com/googleplay/android-developer/answer/9888072
- https://ffmpeg.org/legal.html
- https://www.openh264.org/faq.html
- https://www.via-la.com/licensing-programs/avc-h-264/
- https://accessadvance.com/licensing-programs/hevc-advance/
