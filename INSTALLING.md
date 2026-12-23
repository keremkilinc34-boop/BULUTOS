# Bulut OS 4.2.0 — Kurulum Rehberi

## Yerel kurulum
1. Debian, Fedora veya Arch Linux tabanlı desteklenen bir dağıtım kullan.
2. Depoyu indir:
   ```bash
   git clone https://github.com/keremkilinc34-boop/BULUTOS.git
   cd BULUTOS
   ```
3. ./bulutos.sh komutunu çalıştır.
4. Install on this computer seçeneğini seç.
5. Docker/Podman motorunu, Webtop imajını, masaüstünü ve paylaşımlı belleği seç.
6. Kullanıcı adı, HTTPS portu, saat dilimi ve en az 8 karakterli parolayı gir.
7. Özeti inceleyip kurulumu onayla.

Varsayılan yerel adres https://localhost:3001 olur ve yalnızca 127.0.0.1 adresine bağlanır. İlk bağlantıda kendinden imzalı sertifika uyarısı görülebilir.

## Uzak sunucu kurulumu
1. Yerel bilgisayarda ssh ve scp bulunduğunu doğrula.
2. ssh KULLANICI@SUNUCU_IP ile bağlantıyı test et.
3. ./bulutos.sh içinden Deploy to another server seç.
4. Sunucu, SSH portu, kullanıcı, motor ve masaüstü ayarlarını gir.
5. Özeti kontrol edip dağıtımı onayla.

Uzak kurulum 0.0.0.0 adresine bağlanır. Sağlayıcı güvenlik duvarını ayrıca yapılandır. Masaüstünü doğrudan internete açma; VPN veya kimlik doğrulamalı TLS ters proxy kullan.

## Yönetim ve sorun giderme
Betiği yeniden çalıştırıp yerel/uzak yönetim menüsünden durum, günlük, başlatma/durdurma, yedekleme, tanılama, güncelleme ve kaldırma işlemlerini yapabilirsin. Container kaldırıldığında kalıcı dosyalar silinmez.

- Motor hatasında Docker için docker info, Podman için podman info kontrol et.
- Port kullanımda ise farklı TCP portu seç.
- İmaj indirilemiyorsa internet, DNS ve imaj etiketini kontrol et.
- SSH hatasında sunucu, port, kullanıcı, SSH servisi ve sudo yetkilerini kontrol et.
- Uzak sayfa açılmıyorsa container günlükleri ve güvenlik duvarını kontrol et.

Güvenlik ayrıntıları için SECURITY.md dosyasını oku.
