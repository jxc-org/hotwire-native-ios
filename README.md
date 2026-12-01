# Hotwire Native for iOS

![Swift](https://img.shields.io/badge/Swift-5.3-blue)
![iOS](https://img.shields.io/badge/iOS-14+-green)
![Turbo](https://img.shields.io/badge/Turbo-7+-purple)

[Hotwire Native](https://native.hotwired.dev) is a high-level native framework, available for iOS and Android, that provides you with all the tools you need to leverage your web app and build great mobile apps.

This native Swift library integrates with your [Hotwire](https://hotwired.dev) web app by wrapping it in a native iOS shell. It manages a single WKWebView instance across multiple view controllers, giving you native navigation UI with all the client-side performance benefits of Hotwire.

Read more on [native.hotwired.dev](https://native.hotwired.dev).

## jxc-org fork

This is the jxc-org fork used by birthdaze, gigq, lumberlog and costco-checker. Run the tests with `make test` (the newest available iPhone simulator; `make help` lists the targets). CI runs the same target on a GitHub-hosted macOS runner for pull requests and pushes to main (this repo is public, so it never uses omar or any self-hosted runner).

Closing a modal from the server: `resume_or_redirect_to` (`/resume_historical_location`) closes the modal and does nothing else. `recede_or_redirect_to` (`/recede_historical_location`) closes the modal and also pops the page under it. That is deliberate upstream behavior (see `test_recedeHistoricalLocation` in `Tests/Turbo/Navigator/NavigationHierarchyControllerHistoricalLocationTests.swift`). Over a root page the pop does nothing, so the difference only shows when the modal sits over a pushed page. `refresh_or_redirect_to` closes the modal and reloads the page under it. Use resume when the user should stay where they were. Birthdaze's push-offer sheet used recede and dropped users from the child page to the dashboard; it was fixed in [jxc-org/birthdaze#204](https://github.com/jxc-org/birthdaze/pull/204).

## Contributing

Hotwire Native for iOS is open-source software, freely distributable under the terms of an [MIT-style license](LICENSE). The [source code is hosted on GitHub](https://github.com/hotwired/hotwire-native-bridge). Development is sponsored by [37signals](https://37signals.com/).

We welcome contributions in the form of bug reports, pull requests, or thoughtful discussions in the [GitHub issue tracker](https://github.com/hotwired/hotwire-native-bridge/issues).

---------

© 2024 37signals LLC
