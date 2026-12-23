# Güvenlik politikası

## Güvenlik açığı bildirimi
Parola, özel anahtar, token, sunucu adresi veya istismar ayrıntılarını herkese açık issue içinde paylaşma. GitHub özel güvenlik bildirimi etkinse onu kullan; değilse ayrıntı vermeden özel iletişim kanalı talep et.

## Dağıtım güvenliği
- Webtop masaüstü erişimini ayrıcalıklı erişim olarak kabul et.
- Yerel kurulum 127.0.0.1 adresine bağlanır.
- Uzak kurulum 0.0.0.0 adresine bağlanır; hizmeti doğrudan internete açma.
- VPN veya kimlik doğrulamalı TLS ters proxy tercih et.
- /opt/bulutos dizinini, secrets/bulutos-password dosyasını ve yedekleri koru.
- Parola, SSH özel anahtarı, token veya kişisel verileri depoya ekleme.

Parola ana makinede kısıtlı izinli dosyada saklanır ve container içine salt okunur bağlanır. Bu şifreli bir parola kasası değildir; host root ve container motoru yöneticileri güvenilir kabul edilmelidir.
