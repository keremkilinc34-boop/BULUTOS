# Verifying Cloud Top downloads

To generate a checksum for the exact script you downloaded, run:

~~~
sha256sum cloudtop.sh
~~~

To save and later verify a local checksum file:

~~~
sha256sum cloudtop.sh > SHA256SUMS
sha256sum --check SHA256SUMS
~~~

Generate the checksum from the exact release artifact you downloaded. Do not trust a checksum copied from an untrusted mirror.
