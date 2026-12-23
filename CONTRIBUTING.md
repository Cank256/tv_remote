# Contributing

Thanks for helping. Bug reports, TV test results and pull requests are all
welcome.

## Testing on your TV

The most useful help right now is testing brands the maintainer doesn't own.
LG webOS and Google TV / Android TV support is built but has not been tried on
a real TV yet, and VIDAA support has only been tried as far as the
certificate check.

If you test one, open an issue with:

- the TV brand, model and software version;
- what worked and what didn't (finding the TV, pairing, keys, apps, typing);
- the app's log lines. Run the app with `flutter run` and copy the lines that
  start with `[remote]` or `[scan]`.

Before posting a log, remove anything private: your TV's IP and MAC address,
and any pairing key, token or certificate. The app already masks the Samsung
token as `token=***`.

## Pull requests

1. Fork the repo and create a branch from `main`.
2. Keep changes focused: one fix or feature per pull request.
3. Run `flutter analyze` and `flutter test` before you push. Both should pass
   with no issues.
4. Describe what you changed and how you tested it, including the TV you
   tested on.

## Adding a TV brand

Each brand is one class that extends `BrandRemote`
(`lib/services/brand_remote.dart`):

1. Add the brand to `TvBrand` in `lib/models.dart`.
2. Write `lib/services/<brand>_remote.dart`: connect, pair, and translate the
   app's key names (`TvKey`, Samsung's codes) to the brand's own.
3. Create it in `TvRemote._use` (`lib/services/tv_remote.dart`).
4. Teach `TvScanner.probeAny` (`lib/services/tv_scanner.dart`) to recognise
   the TV without triggering a pairing prompt.
5. Add a row to the Supported TVs table in the README.

## Ground rules

- Never commit secrets: vendor private keys or certificates, pairing tokens,
  or signing keys. VIDAA certificates are imported by each user on their own
  phone for this reason.
- Don't add analytics, accounts or cloud services. The app talks only to the
  TV on the local network.

By contributing, you agree that your contributions are licensed under the
[MIT License](LICENSE).
