# Stixor's DocuSeal

This is [DocuSeal](https://github.com/docusealco/docuseal) with branded emails, running at docuseal.stixor.com. The `stixor` branch is an official DocuSeal release plus the changes below.

## What is different

- Every email uses the Stixor design: logo, heading, document box and button.
- The default email wording and subject lines are in `config/locales/stixor.yml` (English only).
- Emails leave out the "Sent using DocuSeal" line.
- Signing pages keep the DocuSeal credit and add a link to this source code.

## Changing an email

Edit the text in DocuSeal under Settings > Personalization, or in one template's preferences. The design is applied automatically:

| A line on its own that is | becomes |
| --- | --- |
| a link, `[Review and sign]({submitter.link})` | a button |
| bold, `**{submission.name}**` | a grey box |
| italic, `*Any questions? Just reply.*` | a small grey note |

The layout is in `app/views/layouts/mailer.html.erb` and the styles are in `lib/email_branding.rb`.

Optional environment variables:

| Variable | Default |
| --- | --- |
| `EMAIL_HEADER_URL` | the header picture in `public/stixor/email-header.png` |
| `EMAIL_WEBSITE_URL` | `https://stixor.com` |
| `EMAIL_ATTRIBUTION` | off; `true` shows the DocuSeal line in emails |
| `SOURCE_CODE_URL` | this branch |

`public/stixor/email-logo.png` is only there for emails sent before the header picture existed.

## Releasing

Each push to `stixor` builds the image, tests it, and publishes `ghcr.io/stixor-technologies/docuseal:<DocuSeal version>-stixor<build number>`. Set that tag in the DocuSeal service in Coolify and restart it.

## Upgrading DocuSeal

1. Merge the new release tag into `stixor`, for example `git fetch upstream --tags && git merge 3.4.6`.
2. Put the same version in `stixor/DOCUSEAL_VERSION` and push.
3. Back up the DocuSeal volume before changing the tag in Coolify.
4. After the first start on a new version, restart once more. Upgrading to 3.4.5 left sending broken until a second restart, because a database change was not picked up until then.

## Licence

DocuSeal is AGPL-3.0 with an additional term: the DocuSeal credit must stay in interactive user interfaces. So:

- Keep the credit on signing pages.
- Keep this repository public, and keep the "Source code" links, because the AGPL requires offering the source of a modified version to the people who use it.
- Do not commit secrets or client data here.
