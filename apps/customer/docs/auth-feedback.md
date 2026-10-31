# Sign-in, feedback and neutral dark mode

Sign-in uses a centred Karryam mark/wordmark, direct heading, phone/email method
controls, one labelled input and a primary verification-code action. Existing
phone normalisation, validation, autofill and backend authentication are retained.
No unsupported social-login buttons were added. The reference was Airbnb's
phone/email-first sign-in pattern: https://www.airbnb.ie/login .

Permission screens retain the reason access is requested and the optional skip
controls, but remove small promotional labels and replace slogans with functional
headings. Main onboarding imagery and slide navigation are unchanged.

Dark mode uses neutral charcoal canvases, cards, fields and Material containers.
Teal remains the brand action colour; red, amber and green retain semantic roles.
Shared compatibility mapping and map colours use the same neutral base.

Centred response sheets acknowledge cancellation, replacement decisions, support
reports and destructive saved-entry removal. Cancellation success is shown only
when a refreshed vendor order is CANCELLED; otherwise an accepted request is
labelled Cancellation requested. Refund completion is never inferred from a
successful cancellation request. Failed actions keep their existing recovery UI
and show the returned service error. Small reversible changes retain lightweight
feedback rather than adding a blocking modal to every interaction.

Regression coverage exercises cancellation failure, acknowledgement, retry and
success, plus sign-in and both appearance modes.
