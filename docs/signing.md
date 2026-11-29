# Signing and notarisation

Releases are built by the Release workflow. Without the secrets below, the app is ad-hoc signed and people
have to approve it once in **System Settings › Privacy & Security**. With them, the workflow signs the app,
its command-line tool and Sparkle with a Developer ID certificate (hardened runtime), has Apple notarise
the app and the disk image, and staples the tickets, so Devtop opens with a normal double-click.

## What the maintainer needs

1. **Apple Developer Program** membership (individual, US$99 a year): https://developer.apple.com/programs/
2. A **Developer ID Application** certificate. In Xcode: *Settings › Accounts › Manage Certificates › + ›
   Developer ID Application*. Then in Keychain Access, export it with its private key as a `.p12` file
   with a password.
3. An **App Store Connect API key** for the notary service: https://appstoreconnect.apple.com/access/integrations/api
   → *Team Keys* → *+*, access **Developer**. Download the `.p8` file (it can only be downloaded once) and
   note the **Key ID** and **Issuer ID**.

## Repository secrets

Add these under *Settings › Secrets and variables › Actions* (or with `gh secret set`):

| Secret | Value |
|---|---|
| `DEVELOPER_ID_P12` | the `.p12` file, base64: `base64 -i DeveloperID.p12 \| pbcopy` |
| `DEVELOPER_ID_P12_PASSWORD` | the password chosen when exporting it |
| `NOTARY_KEY` | the `.p8` file, base64: `base64 -i AuthKey_XXXX.p8 \| pbcopy` |
| `NOTARY_KEY_ID` | the key's Key ID |
| `NOTARY_ISSUER` | the Issuer ID shown above the keys list |

The next tagged release is then signed and notarised automatically, and its release notes drop the
"Open Anyway" step. Remove the first-launch section from `docs/install.md`, the README and the website at
the same time.

## Signing locally

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/bundle.sh --universal
NOTARY_KEY_PATH=~/keys/AuthKey_XXXX.p8 NOTARY_KEY_ID=XXXX NOTARY_ISSUER=… scripts/notarize.sh dist/Devtop.app
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_KEY_PATH=… NOTARY_KEY_ID=… NOTARY_ISSUER=… scripts/package.sh
spctl --assess --type execute --verbose dist/Devtop.app   # "accepted, source=Notarized Developer ID"
```
