# Repository updates

Locally installed droplets can offer updates from their own public GitHub or
GitLab repository. Declare the repository in the existing `source` field:

```json
"source": {
  "repository": "https://gitlab.com/your-team/your-droplet",
  "license": "MIT"
}
```

Use the repository root URL on `github.com` or `gitlab.com`. GitLab subgroups
are supported. Private repositories and authentication tokens are not supported.

Publish a stable release whose tag is a numeric version, optionally prefixed
with `v`, such as `v1.2.0`. The bundle's `CFBundleShortVersionString` must be
`1.2.0`. Attach exactly one zip named `Name.droplet.zip` containing the built
`.droplet` bundle. Source archives are not installable droplets.

The archive needs a SHA-256 checksum. GitHub's release asset `digest` is used
when it contains a SHA-256 value. Otherwise, attach `Name.droplet.zip.sha256`
to the same release. On GitLab, add both files as release asset links. The
checksum file contains the 64-character hexadecimal digest, optionally
followed by the archive filename:

```sh
ditto -c -k --keepParent .build/Name.droplet Name.droplet.zip
shasum -a 256 Name.droplet.zip > Name.droplet.zip.sha256
```

Droppy checks the declared repository when the installed droplet's Settings
page opens. The options menu also offers **Check for updates**. An **Update**
action appears for a newer numeric version. Checks are cached for 15 minutes;
the explicit check bypasses that cache. Release notes appear in the options
menu. A failed check stays visible instead of claiming the droplet is current.

Downloads are verified against the checksum, droplet ID, version, and declared
repository. Installation uses the same compatibility, linkage, and exact-build
approval rules as choosing a local bundle. By default, an unsigned update asks
before it runs, and release Droppy asks again at each launch. **Don't ask again
for local droplets** turns off these questions for all local builds, including
updates. **Ask before running local droplets** under Settings, Droplet Store, Local
droplets restores them. The opt-out keeps the bundle checks above and grants
broad trust to local builds, rather than approval for a particular repository.

If the previous version has already loaded, the update takes effect after
restarting Droppy. The page says so and offers a restart. Droplets distributed
through Droppy's public Store continue using the Store's reviewed catalog,
checksum, and Developer ID signature requirements.

Repository API references: [GitHub releases](https://docs.github.com/en/rest/releases/releases#get-the-latest-release)
and [GitLab releases](https://docs.gitlab.com/api/releases/#get-the-latest-release).
