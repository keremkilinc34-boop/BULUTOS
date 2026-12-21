# Verifying downloads

To generate checksums from a fresh checkout, run:

```bash
sha256sum nimbora.sh webtop.sh
```

To verify a locally generated checksum file:

```bash
sha256sum --check SHA256SUMS
```

Do not trust a checksum copied from an untrusted mirror. Generate it from the exact release artifact you downloaded or use a signed release when available.