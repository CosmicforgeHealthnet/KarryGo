# Customer onboarding

The customer intro uses the Vendor Inter font files, Karryam teal/navy and three original generated lifestyle photos. No server contract changes were needed.

The customer introduction now uses edge-to-edge photography, a continuous navy gradient, layered type, a custom journey-line detail and swipe parallax. The Karryam logo is reserved for the splash; introduction screens contain no logo. All three stories keep one visual language. Reduced-motion settings disable parallax and page transition motion.

Photo assets are declared individually in pubspec.yaml. After adding assets or fonts, stop the existing Flutter process and launch again; hot restart alone cannot update an already installed asset bundle.

## Preview

From apps/customer, run flutter run. Development starts in Mock onboarding by default. The flask icon opens Data source; switching to Live rebuilds the app with real auth APIs and secure sessions. Release builds always use Live. CUSTOMER_MOCK=false starts a development build in Live.

Mock simulates only introduction, permissions and account setup. It uses the existing auth response shapes and prefilled contact/name details; the verification code is 123456. Permissions are simulated without requesting device access. Photo selection uses a bundled preview image. Mock cannot contact the authentication server and never starts home-screen API/realtime requests. The final preview screen offers replay or Live; other customer features are outside this preview.

Live resumes saved sessions. After completing the introduction, later visits without a session go straight to sign-in. Intro completion is local device state, not a fabricated backend field. Permission denial is nonblocking. Photo setup is optional.

## Backend references

- services/customer-service/internal/features/auth/http/dto.go: phone/email; verification otp, challenge_id and device_id. Optional referrals already exist but no new referral UI was added.
- services/customer-service/internal/features/profile/http/handler.go: profile writes accept first_name and last_name. Verified phone/email are displayed read-only; no unsaved new contact fields are collected.
- Existing media upload and profile/photo-url integration remains the Live photo path.
- Removed the previous unsaved updates/reminders opt-in. OS notifications and marketing consent are separate concerns.

## Generated imagery

Built-in image_gen was used. Assets are saved in apps/customer/assets/onboarding/:

- everyday.png: photoreal editorial Nigerian woman outside a Lagos cafe, smartphone and takeaway bag, cream clothing, teal/navy accents, warm natural light, no text or logos.
- ride.png: photoreal Nigerian man beside a silver sedan on a contemporary leafy Lagos street, navy overshirt, smartphone, natural daylight, no text or logos.
- send.png: photoreal Nigerian customer receiving a kraft parcel from a navy/teal delivery rider at a bright apartment entrance, natural handoff, no text or logos.

The complete generation prompts are recorded in this chat. Photography is illustrative campaign imagery, not a claim about a real order or service outcome.

## Verification

Three focused tests passed: offline auth/profile setup with incorrect-code recovery, and the complete introduction/permission flow at 360x640 and 430x932. Scoped Dart analysis passed with no issues. A rendered preview is generated at build/design-preview/customer-onboarding.png. Physical-device review and Live account creation are not certified by these local checks.

The updated existing OTP/profile/photo account-setup widget regression also passed. Its placeholder remote photo and Live home services are deliberately unavailable in the test environment; that test uses fallback rendering and does not certify those services.

## Cinematic redesign verification

The three focused tests passed again after the full-screen redesign, including Back from permissions restoring the final story. The photo files were verified in the generated test asset bundle. Motion reference: https://developer.apple.com/design/human-interface-guidelines/motion (purposeful, optional motion).

## Permission and account-entry design

Location uses a custom folded-map/coral-pin scene; notifications use a lavender phone, layered message cards and a coral paper plane. These are scalable code-native illustrations with short entrance motion and reduced-motion support, replacing the previous concentric rings and generic icon badge.

The unified account screen uses a curved photographic header, text tabs and one integrated Nigerian number field. Phone/email selection, OTP requests and field/server errors use the existing auth controller. Unimplemented social buttons were removed. No new backend fields or endpoints were introduced.

Rendered review files: build/design-preview/customer-location.png, customer-notifications.png and customer-account.png.

## Selected Human / Everyday concept

The owner selected concept 1. The implemented introduction uses an ivory background, native Inter headlines with a teal accent, dot navigation, transparent photographic cutouts with a teal ribbon, aligned supporting copy and a full-width Get started action. The separate Ride/Send/Food/Shop labels are removed. Swipe or dots explore the three stories; Get started opens optional permissions from any story. Skip and I already have an account go directly to the existing account-entry screen. No separate signup API or unsupported field was introduced.

Built-in image_gen produced three transparent project assets: assets/onboarding/ribbon-everyday.png, ribbon-ride.png and ribbon-send.png. Prompt directions: preserve the approved cutout/ribbon/parcel-vignette composition without phone, text or UI; create a matching Nigerian man/silver-car ride variant; create a matching woman/rider parcel-handoff variant. All use true alpha backgrounds and navy/coral journey accents. Full prompts are in the conversation.

## Verification and account setup refresh

The account flow now shares Inter typography, navy/neutral copy, teal primary actions, plain back navigation and compact progress indicators. Verification uses one accessible input with six visual cells, whole-code paste and one-time-code autofill. Resend has its own feedback and only starts a new cooldown after a new challenge is returned.

Profile details use the backend first_name/last_name fields separately, preserving compound names. Photo selection uses a bottom sheet; removal and skipping are available before saving. The review screen offers edits and holds failed submissions for retry. Photo binding is confirmed before the profile-completion write.

The local setupComplete UI state is entered only after the backend confirms the saved profile and local session persistence succeeds. It is not a new backend field. The confirmation screen offers Home in Live, or replay/Live choices in Mock.

Review renders: customer-verification.png, customer-profile.png, customer-photo.png, customer-review.png and customer-setup-complete.png under build/design-preview.

The focused save-failure/retry regression, both phone-size setup render checks, and the existing complete account-flow/disabled-entry regressions passed. Scoped analysis is checked separately. Widget tests do not certify deployed email/SMS delivery or Media infrastructure.
