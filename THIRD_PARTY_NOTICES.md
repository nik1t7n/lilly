# Third-party notices

Lilly uses [Sparkle](https://github.com/sparkle-project/Sparkle), copyright its contributors, under the MIT License and the additional notices included in Sparkle's distribution.

The exact license shipped by the pinned Sparkle dependency is copied into every Lilly application bundle at `Contents/Resources/ThirdPartyLicenses/Sparkle-LICENSE.txt` during the build. Source distributions can also read it at `.build/checkouts/Sparkle/LICENSE` after `swift package resolve`.

Dependency versions are locked in `Package.resolved`.
