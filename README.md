# VPN Anti-Censorship Setup

Двухзвенная схема обхода блокировок РКН с использованием VLESS + Reality.
Трафик для DPI выглядит как обычный HTTPS к microsoft.com / google.com.

## Архитектура

```
                      ┌──────────────────────────────────┐
                      │       КАК ЭТО ВЫГЛЯДИТ ДЛЯ РКН  │
                      ├──────────────────────────────────┤
 Клиент/MikroTik      │  "HTTPS к www.google.com"        │     РФ Сервер
 ─────────────────────┼──────────────────────────────────┼──────────────
     192.168.88.x     │  TLS 1.3, Chrome fingerprint,    │   Yandex Cloud
                      │  настоящий сертификат Google      │
                      └──────────────────────────────────┘
                                                                  │
                                                                  │
                      ┌──────────────────────────────────┐        │
                      │  "HTTPS к www.microsoft.com"     │        │
                      │  server-to-server, обычный       │        │
                      │  трафик между датацентрами       │        │
                      └──────────────────────────────────┘        │
                                                                  │
                                                           Зарубежный VPS
                                                           (NL/DE/SE/FI)
                                                                  │
                                                                  ▼
                                                             Интернет
```

### Почему именно так?

1. **Два хопа**: ТСПУ "замораживает" прямые соединения к зарубежным IP после 15-20 КБ данных. Relay в РФ обходит это — внутрироссийский трафик менее инспектируется.

2. **VLESS + Reality**: Сервер "заимствует" TLS-сертификат реального сайта (microsoft.com). При попытке зондирования — прозрачно проксирует к настоящему сайту. Неотличим от обычного HTTPS.

3. **XTLS-Vision**: Устраняет паттерн "TLS-в-TLS", который DPI может обнаружить в обычных TLS-прокси.

4. **uTLS**: Отпечаток TLS-соединения байт-в-байт идентичен Chrome.

### Потоки данных

```
┌──────────┐    VLESS+Reality     ┌──────────┐                   ┌──────────┐
│          │    (SNI:google.com)  │          │  VLESS+Reality     │          │
│  Клиент  ├─────────────────────►│  Relay   ├──────────────────►│   Exit   │──► Internet
│(iOS/MikT)│    порт 443/tcp     │  (РФ)    │ (SNI:microsoft)   │  (EU)    │
│          │    ВЕСЬ трафик       │          │                    │          │
└──────────┘                      └────┬─────┘                    └──────────┘
                                       │
                    Relay РЕШАЕТ:       │
                                       ├── youtube.com  → exit (за рубеж)
                                       ├── discord.com  → exit (за рубеж)
                                       ├── claude.ai    → exit (за рубеж)
                                       │
                                       ├── yandex.ru    → direct (РФ IP)
                                       ├── vk.com       → direct (РФ IP)
                                       └── mail.ru      → direct (РФ IP)
```

**Ключевое решение:** Клиент отправляет ВЕСЬ трафик на relay. VPN можно держать
постоянно включенным (always-on на iOS). Маршрутизацией занимается relay-сервер:
- Заблокированные домены → через exit-сервер за рубежом
- Всё остальное → выходит напрямую через российский IP relay-сервера

Списки доменов для маршрутизации за рубеж редактируются на relay-сервере:
см. `relay-server/routes-abroad.json` (справочник) и routing-секцию в конфиге Xray.

## Что понадобится

| Компонент | Требования | Примерная стоимость |
|-----------|------------|---------------------|
| VPS в РФ (relay) | Ubuntu 22.04/24.04, 1 CPU, 512MB RAM | ~300-500 руб/мес (Yandex Cloud) |
| VPS за рубежом (exit) | Ubuntu 22.04/24.04, 1 CPU, 512MB RAM | ~3-5 EUR/мес (Hetzner, OVH) |
| MikroTik роутер | RouterOS v7.x, ARM/ARM64/x86 + USB (для контейнеров) | Уже есть |

### Рекомендуемые провайдеры

**Relay (РФ):**
- Yandex Cloud — стабильный, хорошая связность
- VK Cloud — альтернатива
- EDGE Center

**Exit (за рубежом):**
- Hetzner (Helsinki, Amsterdam) — отличная производительность
- OVH (Франция, Нидерланды)
- Avoid: слишком дешевые VPS (IP могут быть в blacklists)

**Выбор локации exit-сервера:** Финляндия/Швеция ближе географически, но Хельсинки активно мониторится. Нидерланды/Германия — хороший баланс.

## Структура проекта

```
vpn/
├── README.md                       ← Вы здесь
├── exit-server/
│   ├── setup.sh                    # Установка exit-сервера (зарубежный VPS)
│   └── docker-compose.yml          # Альтернатива: Docker-деплой
├── relay-server/
│   ├── setup.sh                    # Установка relay-сервера (РФ VPS)
│   ├── docker-compose.yml          # Альтернатива: Docker-деплой
│   └── routes-abroad.json          # Справочник: какие домены идут за рубеж
├── mikrotik/
│   ├── 01-doh-setup.rsc            # DNS-over-HTTPS (запускать ПЕРВЫМ)
│   ├── 02-routing-rules.rsc        # Селективный роутинг
│   ├── 03-update-antifilter.rsc    # Автообновление списков блокировок
│   ├── 04-container-xray.rsc       # Xray клиент в контейнере MikroTik
│   └── 05-amneziawg-alternative.rsc# Альтернатива через AmneziaWG
├── clients/
│   ├── sing-box-always-on.json     # РЕКОМЕНДУЕМЫЙ: always-on, relay решает роутинг
│   ├── sing-box-config.json        # Альтернатива: всё через proxy (роутинг на клиенте)
│   └── sing-box-selective.json     # Альтернатива: selective на клиенте
└── scripts/
    ├── generate-keys.sh            # Генерация ключей Reality
    ├── check-sni.sh                # Проверка SNI-донора
    └── test-connection.sh          # Тест работоспособности
```

## Пошаговая установка

### Шаг 1: Настройка Exit-сервера (зарубежный VPS)

```bash
# SSH на зарубежный VPS
ssh root@<EXIT_SERVER_IP>

# Скачать и запустить скрипт
curl -sO https://raw.githubusercontent.com/<your-repo>/vpn/main/exit-server/setup.sh
bash setup.sh
```

Скрипт автоматически:
1. Обновит систему и установит зависимости
2. Настроит firewall (порты 22, 443, 2053)
3. Включит BBR congestion control
4. Установит Xray-core и сгенерирует ключи Reality
5. Установит панель 3X-UI для управления
6. Сохранит credentials в `~/exit-server-credentials.env` (включая Private Key — проверьте!)

**После установки:**

1. **Сбросьте пароль 3X-UI** (скрипт может установить случайные creds):
   ```bash
   x-ui setting -username admin -password admin
   x-ui restart
   ```

2. **Let's Encrypt**: при установке 3X-UI спросит про SSL — **пропустите**. Сертификат не нужен для панели администрирования. Порт 80 закрыт firewall, и это нормально.

3. **Откройте 3X-UI**: `http://<EXIT_IP>:2053`, войдите admin/admin

4. **Безопасность панели** (Panel Settings):
   - Смените пароль
   - Смените порт на случайный (например 58431)
   - Задайте Panel Root URL Path (например `/mysecretpanel`)
   - Обновите firewall: `ufw allow 58431/tcp && ufw delete allow 2053/tcp`

5. **Добавьте inbound** (Inbounds → + Add Inbound):

   | Поле | Значение |
   |------|----------|
   | Protocol | `vless` |
   | Port | `443` |
   | **Client section** (раскрывающаяся секция внутри формы): | |
   | ID | UUID из credentials файла |
   | Flow | `xtls-rprx-vision` |
   | Authentication | `x25519` |
   | decryption | `none` |
   | encryption | `none` |
   | Transmission | `tcp` |
   | Security | `reality` |
   | uTLS | `chrome` |
   | Target | `www.microsoft.com:443` |
   | SNI | `www.microsoft.com,microsoft.com` |
   | Private Key | из credentials файла |
   | Short IDs | из credentials файла |

   > **Важно**: `encryption: none` и `decryption: none` — это правильно для VLESS. Шифрование обеспечивает Reality (TLS 1.3), а не сам протокол VLESS.

   Проверка: `ss -tlnp | grep 443` — должен показать xray на порту 443.

6. **Скопируйте credentials** на relay-сервер:
   ```bash
   scp ~/exit-server-credentials.env root@<RELAY_IP>:~/
   ```

### Шаг 2: Настройка Relay-сервера (российский VPS)

```bash
# SSH на российский VPS (работает и без root, через sudo)
ssh user@<RELAY_SERVER_IP>

# Скопировать credentials с exit-сервера
scp root@<EXIT_IP>:~/exit-server-credentials.env ~/

# Скачать и запустить скрипт
curl -sO https://raw.githubusercontent.com/<your-repo>/vpn/main/relay-server/setup.sh
sudo bash setup.sh
```

Скрипт автоматически:
1. Загрузит credentials exit-сервера
2. Настроит систему аналогично exit-серверу
3. Сгенерирует отдельную пару ключей для relay
4. Установит 3X-UI
5. Создаст конфиг с цепочкой: `inbound (VLESS+Reality) → outbound (VLESS к exit)`
6. Сохранит credentials и share-link для клиентов

**После установки:**

1. **Сбросьте пароль** и **пропустите Let's Encrypt** — аналогично exit-серверу (см. выше)

2. **Безопасность панели** — аналогично exit: смена порта, URI path, пароля

3. **Добавьте inbound** — аналогично exit-серверу, но с relay-ключами:
   - SNI: `www.google.com,google.com` (другой донор, чем на exit)
   - Target: `www.google.com:443`
   - Ключи: из `~/relay-server-credentials.env`

4. **Добавьте outbound** (Outbounds → + Add Outbound) — подключение к exit:

   | Поле | Значение |
   |------|----------|
   | Protocol | `vless` |
   | Tag | `exit-vless` |
   | Address | IP exit-сервера |
   | Port | `443` |
   | ID | UUID exit-сервера |
   | encryption | `none` |
   | Transmission | `tcp` |
   | Security | `reality` |
   | SNI | `www.microsoft.com` |
   | Public Key | PUBLIC KEY exit-сервера |
   | Short ID | Short ID exit-сервера |
   | uTLS | `chrome` |

   > **Важно**: 3X-UI может "терять" секцию `settings` (vnext/users) при сохранении outbound. Проверьте JSON после сохранения — если `settings: {}` пустой, отредактируйте JSON вручную.

5. **Добавьте routing rules** (Routing Rules → + Add Rule):
   - Rule 1: Domain = `geosite:youtube,geosite:google,...` → Outbound: `exit-vless`
   - Rule 2: IP = `geoip:us,geoip:gb,...` → Outbound: `exit-vless`
   - Rule 3: Protocol = `bittorrent` → Outbound: `block`
   - Полный список доменов: `~/xray-configs/relay-config.json`

6. **Проверка**: `ss -tlnp | grep 443` — xray на 443

7. **Share-link для клиентов**: `cat ~/client-share-link.txt`

8. **Ограничение exit-сервера** (на exit-сервере после настройки relay):
   ```bash
   ufw delete allow 443/tcp
   ufw allow from <RELAY_IP> to any port 443 proto tcp comment "Only relay"
   ```

### Шаг 3: Настройка MikroTik

MikroTik может работать в двух режимах:

**Режим A — Весь трафик через relay (аналог iOS always-on):**
Роутер отправляет всё на relay, relay маршрутизирует. Проще всего.

**Режим B — Селективный роутинг на роутере:**
Роутер сам решает, какой трафик отправить через relay (на основе address-lists
и antifilter). Полезно, если хотите минимизировать нагрузку на relay.

#### Вариант A: Xray в контейнере (рекомендуется)

Требует RouterOS v7.x на ARM/ARM64/x86 с USB-накопителем.

```
# 1. Сначала настройте DoH (обязательно!)
/import file-name=01-doh-setup.rsc

# 2. Включите контейнеры (потребуется перезагрузка!)
/system/device-mode/update container=yes
# >>> ПЕРЕЗАГРУЗИТЕ РОУТЕР <<<

# 3. Настройте контейнер Xray по инструкции в 04-container-xray.rsc
#    (заполните credentials из relay-server-credentials.env)

# Для режима A (весь трафик через relay):
# Просто пропишите default route через контейнер для всех LAN-клиентов

# Для режима B (селективный):
# 4. Настройте address-lists и mangle
/import file-name=02-routing-rules.rsc

# 5. Настройте автообновление списков РКН
# (импортируйте 03-update-antifilter.rsc как системный скрипт)
```

#### Вариант B: AmneziaWG (проще, если контейнеры не поддерживаются)

На relay-сервере дополнительно поднимается AmneziaWG-сервер. MikroTik подключается к нему как WireGuard-клиент (или через AmneziaWG-контейнер).

См. `mikrotik/05-amneziawg-alternative.rsc`.

### Шаг 4: Настройка клиентских устройств

#### Принцип: always-on VPN, роутинг на сервере

Клиент отправляет **весь** трафик на relay-сервер. Relay сам решает, что
отправить за рубеж, а что выпустить через российский IP. Это позволяет:
- Держать VPN постоянно включенным на iOS/Android
- Не разряжать батарею клиентским роутингом
- Менять правила маршрутизации централизованно на сервере
- Не обновлять конфиги на десятках устройств при изменении списков

#### Мобильные устройства (iOS/Android) — рекомендуемый способ

1. Установите **Hiddify** (open-source) из App Store / Google Play
2. Импортируйте share-link из `~/client-share-link.txt` на relay-сервере
   (через QR-код из 3X-UI или скопировав ссылку)
3. В настройках Hiddify:
   - Region: Other
   - Routing: **All traffic** (весь трафик через прокси — relay сам разберётся)
   - Enable VPN → включите "Connect on Demand" / автоподключение
4. Готово. VPN можно не выключать.

#### Desktop (Windows/Mac/Linux)

1. Установите **Hiddify** или **sing-box**
2. Для sing-box: используйте `clients/sing-box-always-on.json` (рекомендуемый)
3. Замените `<PLACEHOLDERS>` значениями из relay-server-credentials.env

#### Заполнение плейсхолдеров в конфигах клиентов

В файлах `clients/*.json` замените:
```
<RELAY_SERVER_IP>  → IP relay-сервера в РФ
<RELAY_UUID>       → UUID из relay-server-credentials.env
<RELAY_PUBLIC_KEY> → Public key relay-сервера
<RELAY_SHORT_ID>   → Short ID relay-сервера
```

#### Альтернативные конфиги клиентов (если не хотите always-on)

- `sing-box-config.json` — роутинг на клиенте: .ru напрямую, остальное через прокси
- `sing-box-selective.json` — роутинг на клиенте: только конкретные сайты через прокси

Эти конфиги дублируют логику роутинга на стороне клиента. Полезны, если relay
временно недоступен и нужно подключиться напрямую к exit-серверу.

### Шаг 5: Управление списками маршрутизации на relay

Relay-сервер решает, какие домены отправить через exit. Редактирование:

#### Через 3X-UI (GUI)

1. Откройте `http://<RELAY_IP>:2053`
2. Xray Settings → JSON config
3. Найдите `routing.rules` → правило с `"outboundTag": "exit-vless"`
4. Добавьте домен в массив `domain`, например: `"domain:newsite.com"`
5. Save → Restart Xray

#### Через SSH

```bash
ssh root@<RELAY_IP>

# Редактировать конфиг
nano /etc/x-ui/xray-config.json    # или где 3X-UI хранит конфиг
# Добавить домен в routing.rules → domain массив
# Сохранить

x-ui restart
```

#### Формат записей

```json
"domain:example.com"           // example.com + все поддомены (*.example.com)
"full:exact.example.com"       // только exact.example.com
"geosite:youtube"              // встроенный список YouTube + CDN
"regexp:.*\\.blogspot\\..*"    // регулярное выражение
```

Справочник всех доступных geosite и форматов: `relay-server/routes-abroad.json`

## Как это работает: детали

### VLESS + Reality: механизм маскировки

```
   Клиент                        Relay сервер                   microsoft.com
     │                               │                               │
     │  1. ClientHello               │                               │
     │  SNI: www.google.com          │                               │
     │  uTLS fingerprint: Chrome     │                               │
     │──────────────────────────────►│                               │
     │                               │  2. Xray перехватывает        │
     │                               │     и запрашивает реальный    │
     │                               │     ServerHello у google.com  │
     │                               │──────────────────────────────►│
     │                               │                               │
     │                               │  3. Получает настоящий        │
     │                               │     сертификат Google         │
     │                               │◄──────────────────────────────│
     │                               │                               │
     │  4. ServerHello с настоящим   │                               │
     │     сертификатом Google       │                               │
     │     + скрытая HMAC-авторизация│                               │
     │◄──────────────────────────────│                               │
     │                               │                               │
     │  5. Если HMAC валиден →       │                               │
     │     проксируем трафик         │                               │
     │     Если HMAC невалиден →     │                               │
     │     перенаправляем на         │                               │
     │     реальный google.com       │                               │
     │                               │                               │
```

**Для ТСПУ/DPI это выглядит как:**
- Обычное TLS 1.3 соединение с www.google.com
- TLS fingerprint идентичен Chrome
- Сертификат — настоящий сертификат Google
- При зондировании сервер отвечает как настоящий Google

### Routing: как relay решает, куда отправить трафик

```
  Зашифрованный пакет от клиента приходит на Relay
         │
         ▼
  ┌──────────────────────┐
  │ Xray sniffing        │
  │ Извлекает домен из   │
  │ TLS SNI / HTTP Host  │
  └──────────┬───────────┘
             │
             ▼
  ┌──────────────────────┐
  │ Routing rules        │
  │ (relay-config.json)  │
  │                      │
  │ Домен в списке       │
  │ "exit-vless"?        │──── ДА ──► Outbound "exit-vless" → Exit сервер → Internet
  │                      │
  │ geosite:youtube?     │──── ДА ──► Outbound "exit-vless"
  │ geosite:facebook?    │──── ДА ──► Outbound "exit-vless"
  │ domain:claude.ai?    │──── ДА ──► Outbound "exit-vless"
  │ ...                  │
  └──────────┬───────────┘
             │ НЕТ (не в списке)
             ▼
  ┌──────────────────────┐
  │ domainStrategy:      │
  │ IPIfNonMatch         │
  │                      │
  │ Резолвим домен в IP, │
  │ проверяем geoip      │
  │                      │
  │ IP в geoip:us/gb/de? │──── ДА ──► Outbound "exit-vless"
  │                      │
  └──────────┬───────────┘
             │ НЕТ
             ▼
  ┌──────────────────────┐
  │ Default outbound:    │
  │ "direct" (freedom)   │
  │                      │
  │ Трафик выходит через │
  │ российский IP relay  │──────────► Напрямую в интернет (РФ IP)
  └──────────────────────┘
```

**Ключевой момент:** `sniffing` с `routeOnly: true` позволяет Xray
извлекать домен назначения из зашифрованного трафика (по TLS SNI),
не модифицируя сам пакет. Это то, что делает серверный роутинг возможным.

### MikroTik routing (если используете селективный режим на роутере)

```
  Пакет от устройства (192.168.88.x)
         │
         ▼
  ┌─────────────────────┐
  │ Firewall Mangle     │
  │ chain=prerouting     │
  │                      │
  │ dst в address-list   │──── НЕТ ───► Обычный роутинг (напрямую)
  │ "route-via-vpn" ?    │
  │                      │
  └──────────┬───────────┘
             │ ДА
             ▼
  ┌─────────────────────┐
  │ mark-routing         │
  │ = vpn-table          │
  └──────────┬───────────┘
             │
             ▼
  ┌─────────────────────┐
  │ Routing table:       │
  │ vpn-table            │
  │ gateway →            │
  │ Xray container       │
  │ (192.168.89.2)       │
  └──────────┬───────────┘
             │
             ▼
  ┌─────────────────────┐
  │ Xray контейнер       │
  │ VLESS → Relay        │
  └─────────────────────┘
```

### DNS: почему DoH обязателен

Без DNS-over-HTTPS:
1. Устройство запрашивает `youtube.com` у DNS провайдера
2. Провайдер возвращает поддельный IP (DNS poisoning)
3. Даже с работающим VPN — сайт не откроется

С DNS-over-HTTPS:
1. MikroTik отправляет DNS-запрос через зашифрованный HTTPS к Google DNS
2. Провайдер видит только HTTPS-трафик к `dns.google` (8.8.8.8)
3. Возвращается реальный IP youtube.com
4. Mangle правило перехватывает трафик к этому IP → через VPN

### antifilter.download: автоматические списки

Сервис antifilter.download агрегирует реестр блокировок РКН и выдает списки IP в разных форматах:

| Файл | Описание | Кол-во записей |
|------|----------|---------------|
| `allyouneed.lst` | Оптимальная сводка (рекомендуется) | ~14 000 |
| `ipsum.lst` | Индивидуальные IP, объединенные в подсети | varies |
| `subnet.lst` | Заблокированные подсети | varies |
| `domains.lst` | Заблокированные домены | varies |

Формат `.rsc` — готов к импорту в MikroTik: `https://antifilter.download/list/allyouneed.rsc`

## Обслуживание и обновления

### Еженедельно
- Xray-core обновляется автоматически (настроен cron)
- Проверяйте логи: `x-ui log` на обоих серверах

### Ежемесячно
- Проверяйте, не добавился ли IP вашего exit-сервера в блокировки
- Тестируйте соединение: `bash scripts/test-connection.sh`
- Обновляйте 3X-UI: `x-ui update` на обоих серверах

### Если перестало работать

1. **Проверьте, работает ли exit-сервер:** откройте 3X-UI панель
2. **Проверьте relay-сервер:** откройте его 3X-UI панель
3. **Проверьте IP на блокировку:**
   ```bash
   # С мобильного интернета (без VPN) попробуйте:
   curl -v https://<EXIT_IP>:443
   # Если timeout — IP заблокирован, нужен новый VPS
   ```
4. **Обновите Xray-core** на обоих серверах:
   ```bash
   bash -c "$(curl -sL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
   x-ui restart
   ```
5. **Смените SNI-донора** если текущий перестал работать
6. **Fallback через CDN:** Настройте VLESS через Cloudflare WebSocket как запасной канал

### Смена SNI-донора

Если ТСПУ начал блокировать трафик к определенному SNI:

1. Выберите новый домен: `bash scripts/check-sni.sh www.apple.com`
2. В 3X-UI → Inbounds → Edit → Reality Settings:
   - Измените `dest` и `serverNames` на новый домен
3. Обновите клиентские конфиги (`sni` поле)

## Безопасность

### Важные правила

1. **Всегда меняйте** пароли 3X-UI сразу после установки
2. **Порт 3X-UI панели** — закройте после настройки и используйте SSH-туннель:
   ```bash
   ufw delete allow 2053/tcp  # или ваш кастомный порт
   ssh -L 2053:127.0.0.1:2053 user@SERVER_IP  # доступ через localhost
   ```
3. **Не используйте** эти серверы для чего-то кроме прокси — не храните на них данные
4. **Xray версия 25.12.8+** обязательна — старые версии обнаруживаются через анализ TLS NewSessionTicket
5. **Не ставьте** на серверы WireGuard/OpenVPN/Shadowsocks — это может привлечь внимание к IP

### Что ТСПУ может видеть

| Параметр | Что видит ТСПУ | Риск |
|----------|---------------|------|
| IP назначения | IP relay-сервера в Yandex Cloud | Низкий (легитимный РФ хостинг) |
| SNI | www.google.com | Низкий (обычный трафик) |
| TLS fingerprint | Chrome | Нулевой (идентичен настоящему) |
| Сертификат | Настоящий сертификат Google | Нулевой |
| Объем трафика | Зашифрованный HTTPS | Средний (аномальный объем может привлечь внимание) |
| Паттерны | Стандартный TLS 1.3 | Низкий (Vision устраняет TLS-in-TLS) |

### Что ТСПУ НЕ может видеть

- Содержимое трафика (зашифровано)
- Конечные адреса назначения (скрыты за relay/exit)
- Факт использования прокси (маскируется под HTTPS)
- Настоящий протокол (VLESS неотличим от HTTPS)

## Юридическая справка

- Использование VPN для личных целей **не является незаконным** в РФ
- Штрафы предусмотрены за **рекламу** VPN-сервисов (до 500 000 руб с сентября 2025)
- Использование VPN при совершении других правонарушений может быть **отягчающим обстоятельством**
- Обязанность блокировать VPN лежит на **операторах связи**, не на пользователях

## Типичные проблемы при установке

### 3X-UI: не открывается панель после установки

**Причина**: порт 2053 не открыт в firewall. Скрипт открывает только 22 и 443.

**Решение**: `ufw allow 2053/tcp` или используйте SSH-туннель:
```bash
ssh -L 2053:127.0.0.1:2053 root@SERVER_IP
# затем в браузере: http://localhost:2053
```

### 3X-UI: не пускает с паролем из установки

**Причина**: автоматическая установка (с `echo y | install.sh`) может задать случайные creds.

**Решение**:
```bash
x-ui setting -username admin -password admin
x-ui restart
```

### Let's Encrypt: ошибка при установке 3X-UI

**Причина**: порт 80 закрыт в firewall (и правильно закрыт).

**Решение**: пропустить. SSL-сертификат нужен только для веб-панели 3X-UI, НЕ для VPN-туннеля. VPN использует Reality с собственной криптографией (x25519). Для панели достаточно самоподписанного сертификата или SSH-туннеля.

### Private Key пустой в credentials файле

**Причина**: формат вывода `xray x25519` мог измениться между версиями.

**Решение**: сгенерировать заново и обновить файл:
```bash
xray x25519
# Вывод:
# Private key: XXXXX
# Public key:  YYYYY
# Обновить credentials файл вручную
```

### encryption/decryption: что ставить?

Для VLESS **всегда** `none` в обоих полях. Это не отключает шифрование — шифрование обеспечивает Reality (TLS 1.3). VLESS сам по себе не реализует шифрование, это by design.

### Flow: не могу найти поле в 3X-UI

Поле `Flow` находится **внутри секции клиента** (Client), а не в основной форме inbound. Нужно раскрыть/развернуть секцию клиента. Значение: `xtls-rprx-vision`.

### Authentication: x25519 или ml-kem?

Выбирайте **x25519** — стандартный вариант. ml-kem — экспериментальная пост-квантовая криптография.

### Outbound теряет settings при сохранении в 3X-UI

**Проблема**: 3X-UI может сбросить `settings` (vnext с адресом/UUID) на пустой `{}`.

**Решение**: после сохранения outbound, откройте его JSON-представление и проверьте что `settings.vnext` содержит адрес и пользователей. Если потерялось — отредактируйте JSON напрямую или используйте тест outbound для диагностики.

### Test outbound: "encryption none" ошибка

**Ошибка**: `VLESS users: please add/set "encryption":"none" for every user`

**Причина**: в outbound в секции users пропало поле `encryption: none`.

**Решение**: отредактируйте outbound, убедитесь что encryption = `none`.

### Test outbound: connection reset by peer

**Возможные причины**:
1. Firewall на exit-сервере не пускает IP relay → проверьте `ufw status` на exit
2. Short ID не совпадает между exit inbound и relay outbound
3. UUID не совпадает
4. Public Key не совпадает (были перегенерированы ключи, а credentials не обновлён)

**Диагностика**: с relay-сервера проверьте связь с exit:
```bash
curl -v --max-time 5 https://<EXIT_IP>:443 2>&1 | head -20
# Если TLS handshake проходит — проблема в настройках, не в сети
```

### VPN подключается, но сайты не открываются

**Причина**: share-link содержит неправильный Public Key (ключи были перегенерированы после создания ссылки).

**Решение**: пересоберите share-link с актуальными данными:
```bash
source ~/relay-server-credentials.env
echo "vless://${RELAY_UUID}@${RELAY_SERVER_IP}:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.google.com&fp=chrome&pbk=${RELAY_PUBLIC_KEY}&sid=${RELAY_SHORT_ID}&type=tcp#relay-vless-reality"
```

### Как безопасно обращаться к панели после закрытия порта

SSH-туннель — самый безопасный способ:
```bash
ssh -L 2053:127.0.0.1:2053 user@SERVER_IP
# Панель доступна на http://localhost:2053
# Если меняли порт панели, замените 2053 на ваш порт
```

## Ссылки

- [Xray-core](https://github.com/XTLS/Xray-core) — ядро VLESS+Reality
- [3X-UI](https://github.com/MHSanaei/3x-ui) — панель управления
- [sing-box](https://github.com/SagerNet/sing-box) — клиентская платформа
- [Hiddify](https://github.com/hiddify/hiddify-app) — клиент (все платформы)
- [antifilter.download](https://antifilter.download/) — списки блокировок РКН
- [ntc.party](https://ntc.party/) — сообщество по обходу блокировок
- [net4people/bbs](https://github.com/net4people/bbs) — обсуждение цензуры
