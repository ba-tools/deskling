# Contributing to Deskling

Thank you for helping. Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).

## Bugs and ideas

Open an [issue](https://github.com/ba-tools/deskling/issues). The bug form asks for what we need.

Issues are public: take out anything private from logs and screenshots first. Report a security
problem privately instead, as [SECURITY.md](SECURITY.md) describes.

## Code

Pull requests are welcome. For anything bigger than a small fix, open an issue first so we can agree
on it. Keep each pull request to one change, and run the checks below.

You need Xcode 26. Open `Deskling.xcodeproj`, run the **Deskling** scheme's tests, and check that the app
builds. The project file is generated: change `project.yml` and run `xcodegen generate` rather than
editing it by hand. `scripts/package-macos.sh` makes a disk image without a signing account.

Releases are made by the maintainers, as the [release guide](docs/RELEASING.md) describes.

By sending a pull request you agree that your change is published under the [MIT License](LICENSE).
