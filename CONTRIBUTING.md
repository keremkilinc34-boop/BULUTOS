# Katkıda bulunma

Katkıların için teşekkürler.

- bulutos.sh tek dosyalı ana kurulum betiği olarak korunmalıdır.
- Python, Paramiko veya sshpass çalışma zamanı gereksinimi eklenmemelidir.
- Test edilmemiş özellikler çalışıyor gibi tanıtılmamalıdır.
- Kullanıcı verileri güncelleme sırasında korunmalıdır.
- Yerel kurulum varsayılan olarak loopback adresinde kalmalıdır.
- Parola, SSH anahtarı, token, yedek veya sunucu verileri gönderilmemelidir.

Kontroller:
```bash
bash -n bulutos.sh
shellcheck -x -S error bulutos.sh
bash bulutos.sh --version
bash bulutos.sh --help
```

Gerçek Docker/Podman testini sözdizimi kontrolünden ayrı belirt. Davranış değişikliklerinde README.md, INSTALLING.md, SECURITY.md ve CHANGELOG.md dosyalarını güncelle.
