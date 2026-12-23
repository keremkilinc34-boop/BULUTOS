<div align="center">

<img src="bulut-os-banner.svg" width="100%" alt="Bulut OS — Linux desktop deployment">

# Bulut OS

### Her masaüstü, tek merkezde.

</div>

Bulut OS, LinuxServer Webtop tabanlı tek dosyalı bir Bash kurulum ve yönetim aracıdır. Bu bilgisayara tarayıcıdan erişilebilen Linux masaüstü kurabilir veya SSH üzerinden başka bir Linux sunucusuna dağıtım yapabilir.

**Sürüm: 4.2.0**

> Windows ve macOS seçenekleri yalnızca KDE görünüm profilleridir; gerçek Windows veya macOS işletim sistemi kurmaz.

## Özellikler
- Debian, Fedora ve Arch Linux tabanlı sistemlerde yerel kurulum.
- SSH üzerinden uzak Linux sunucusuna kurulum.
- Docker veya Podman seçimi ve desteklenen paket yöneticileriyle kurulum.
- Debian, Ubuntu, Fedora, Arch Linux ve Alpine Webtop imajları.
- KDE Plasma, XFCE, MATE, i3 ve Ubuntu için LXQt seçenekleri.
- Windows benzeri ve macOS benzeri KDE görünüm profilleri.
- 768 MB, 1 GB ve 2 GB paylaşımlı bellek seçenekleri.
- Ok tuşlarıyla gezinilebilen terminal menüsü.
- Parolanın kısıtlı izinlerle ana makinede saklanması.
- Durum, günlük, yedekleme, tanılama, imaj güncelleme ve geri alma işlemleri.

## Gereksinimler
Yerel kurulum için Bash, internet, desteklenen Linux dağıtımı ve sudo yetkisi gerekir. Uzak kurulum için yerel bilgisayarda ssh/scp, sunucuda SSH erişimi ve root veya sudo yetkisi gerekir. Python, Paramiko, sshpass, KVM veya ayrı shell modülleri çalışma zamanı gereksinimi değildir.

## Hızlı başlangıç
```bash
git clone https://github.com/keremkilinc34-boop/BULUTOS.git
cd BULUTOS
chmod +x bulutos.sh
./bulutos.sh
```

Yardım: `bash bulutos.sh --help` — Sürüm: `bash bulutos.sh --version`

Varsayılan HTTPS portu 3001'dir. Yerel kurulum yalnızca 127.0.0.1 adresine bağlanır.

## Veri konumları
Varsayılan dizin /opt/bulutos:
- config/ — kalıcı masaüstü yapılandırması.
- secrets/bulutos-password — kısıtlı izinli parola dosyası.
- bulutos.conf — kurulum yapılandırması.
- backups/ — yedekler.

Yerel veri dizini BULUTOS_DATA_DIR, uzak veri dizini BULUTOS_REMOTE_BASE ortam değişkeniyle değiştirilebilir. Container kaldırıldığında kalıcı dosyalar silinmez.

## Ağ ve güvenlik
Uzak kurulum 0.0.0.0 adresine bağlanır; güvenlik duvarı ayrıca yapılandırılmalıdır. Masaüstünü doğrudan internete açma; VPN veya kimlik doğrulamalı TLS ters proxy kullan. Parola dosyası şifreli kasa değildir. Parola, SSH anahtarı, token veya kişisel verileri GitHub'a yükleme.

## Hata bildirimi
Issues → New issue → Bug report bölümünden bildirim oluştur. Sürümü, Linux dağıtımını, motoru, hata adımlarını ve günlükleri ekle. Parola, SSH özel anahtarı, token veya gizli sunucu bilgisi paylaşma.

## Testler
GitHub Actions Bash sözdizimini, ShellCheck'i, --version ve --help çıktısını kontrol eder. Bu kontroller canlı Docker/Podman dağıtım testi yerine geçmez.

## Üst proje
- https://docs.linuxserver.io/images/docker-webtop/
- https://github.com/linuxserver/docker-webtop

## Lisans
Bulut OS betiği ve belgeleri MIT lisanslıdır. Üçüncü taraf bileşenler kendi lisanslarına tabidir.
