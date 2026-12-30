# Publish one Open Bot release

Use the same source revision and version for Windows, macOS and iPhone. Keep the verified packages and their receipts in separate input folders. Check the revision and archive digest of every downloaded CI artifact before extracting it. A checksum inside a downloaded archive alone cannot establish its origin.

1. Build Windows with `npm run desktop:release:win -- --offline` and macOS with `npm run desktop:release:mac`. Run `node desktop/verify-release.cjs --desktop` on each host. Keep the generated `.sha256` next to its installer.
2. Use the verified `iphone-unsigned` workflow artifact with its `SHA256SUMS.txt`. Leave signing to the device owner.
3. From the repository root, pass the three folders in Windows, Mac, iPhone order and a new output path. The output parent must already exist.

```sh
node scripts/stage-release.cjs build/windows build/mac build/iphone build/combined
```

The command checks the current version's three filenames and digests, copies only the packages and checks the copies before publishing the directory. It refuses to reuse an existing output directory. It does not replace native package inspection, installation tests or code signing.

4. On the release workstation run `node scripts/sign-updates.cjs build/combined`. This rechecks all three packages, signs the exact manifest bytes with the Ed25519 key at `~/.openbot-release/updates.pem`, and verifies the result against the public key pinned in the desktop app. Keep the private key outside the repository and off GitHub. Maintain a protected backup. A replacement key requires a trusted client migration.

5. Upload the three packages, combined `SHA256SUMS.txt` and detached `SHA256SUMS.txt.sig` to one draft tagged `v<version>` at the verified commit. Check all five GitHub asset digests against local files before publishing. Keep source tags when retiring superseded downloads. Never publish a partial platform set. This signature authenticates updates independently of Apple and Windows platform signing.
