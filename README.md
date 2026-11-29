# L2 Auto Server (L2J Mobius + Docker)

[![Platform](https://img.shields.io/badge/platform-Linux-blue)]()
[![Docker](https://img.shields.io/badge/docker-required-2496ED?logo=docker&logoColor=white)]()
[![Java](https://img.shields.io/badge/java-27-orange?logo=openjdk&logoColor=white)]()
[![License](https://img.shields.io/badge/license-MIT-green)]()

Скрипт автоматической загрузки, компиляции, настройки и развёртывания сервера **Lineage 2** (сборки [L2J Mobius](https://gitlab.com/MobiusDevelopment/L2J_Mobius)) в Docker-контейнерах.

Скрипт полностью интерактивен: спрашивает хронику, пути, порты и IP-адреса, а затем сам скачивает исходники, компилирует их, настраивает конфиги, поднимает MariaDB, импортирует SQL и запускает LoginServer + GameServer.

---

## 🚀 Быстрый запуск

Выполните в консоли сервера:

```bash
curl -fsSL https://raw.githubusercontent.com/TheSith05/L2_auto_server/main/deploy_l2.sh -o deploy_l2.sh && \
sed -i 's/\r$//' deploy_l2.sh && \
chmod +x deploy_l2.sh && \
sudo ./deploy_l2.sh
```

> ⚠️ `sudo` обязателен: скрипт ставит пакеты через `apt-get`, работает с портами и создаёт контейнеры.
> После запуска следуйте интерактивным подсказкам (выбор хроник → пути → порты → IP).

---
## Запуск нескольких серверов одновременно

Если у вас уже стоит сервер L2, при установке второго выберите привязку к отдельному IP (например, `192.168.1.201` или `127.0.0.2` для WSL2).

Если **первый** сервер был установлен без привязки к IP, откройте его `docker-compose.yaml`, добавьте IP перед портами и перезапустите:

```yaml
ports:
  - "192.168.1.100:2106:2106" # было "2106:2106"
```

## 📜 Поддерживаемые хроники — 37 версий из L2J Mobius

### Main (15)
`01.0 Ertheia` · `02.5 Underground` · `03.0 Helios` · `04.0 GrandCrusade` · `05.0 Salvation` · `06.0 Fafurion` · `07.0 PreludeOfWar` · `08.2 Homunculus` · `09.2 ReturnOfTheQueenAnt` · `10.3 MasterClass` · `11.3 Shinemaker` · `12.3 Superion` · `13.1 OrcVillage` · `13.2 WolfWaker` · `14.1 SamuraiCrow`

### Legacy (5)
`C1 HarbingersOfWar` · `C4 ScionsOfDestiny` · `CT 0 Interlude` · `CT 2.4 Epilogue` · `CT 2.6 HighFive`

### Classic (9)
`1.0` · `1.5 AgeOfSplendor` · `2.0 Saviors` · `2.5 Zaken` · `2.7 Antharas` · `2.9 SecretOfEmpire` · `2.9.5 Saviors` · `3.0 TheKamael` · `3.5 TalesUntold`

### Essence (8)
`04.2 DwellingOfSpirits` · `05.2 FrostLord` · `06.3 Crusader` · `07.3 SevenSigns` · `08.3 Guardians` · `09.1 Warg` · `09.2 RoseVain` · `10.1 SamuraiCrow`

---

## ⚙️ Что делает скрипт

### 1. Проверка зависимостей
- `git`, `unzip` — при отсутствии предлагает установить через `apt-get`
- `docker` + `docker compose` — при отсутствии предлагает установить через [get.docker.com](https://get.docker.com)
- Проверяет, что демон Docker запущен

### 2. Интерактивный выбор параметров
| Параметр | Значение по умолчанию |
|---|---|
| Категория и версия хроник | — (обязательный выбор) |
| Базовый путь | `/mnt/nvme/AppData` |
| Название папки проекта | `l2_essence` |
| Имя Docker-проекта и сети | `l2_esse_dock` |
| Локальный IP | `192.168.1.100` |
| Внешний IP | = локальный |
| Порт LoginServer | `2106` |
| Порт GameServer | `7777` |

**Валидация:**
- Путь должен быть абсолютным (`/...`), проверяется свободное место через `df -h`
- Порты: диапазон `1–65535`, проверка занятости через `ss -tuln` (fallback — `docker ps`)
- Если порт занят — предлагает выбрать другой

### 3. Скачивание и сборка
- `git clone --depth 1 --filter=blob:none --sparse` — быстрое скачивание только нужной ветки
- Компиляция через **Ant** внутри свежего контейнера `eclipse-temurin:27-jdk`

### 4. Настройка конфигов
- `Server.ini` (game): `LoginHost = l2-login`, `GameserverPort = ${GAME_PORT}`
- `LoginServer.ini` (login): `LoginHostname = 0.0.0.0`
- `Database.ini` (оба): `URL = jdbc:mysql://l2-db:3306/l2jmobius?...`, `Password = root`
- `ipconfig.xml` — генерируется заново: для `192.168/16`, `172.16/12`, `10/8` выдаёт `LOCAL_IP`, для `127/8` — `127.0.0.1`

### 5. Docker Compose — три сервиса
| Контейнер | Образ | Heap | Порт |
|---|---|---|---|
| `*-db` | `mariadb:11.4` | — | 3306 (только внутри сети) |
| `*-login` | `eclipse-temurin:27-jdk` | `-Xmx256m` | `${LOGIN_PORT}:2106` |
| `*-game` | `eclipse-temurin:27-jdk` | `-Xmx4G` | `${GAME_PORT}:${GAME_PORT}` |

БД: `l2jmobius`, root-пароль: `root` (для локального использования; **смените в проде**).

### 6. Импорт БД и запуск
- Ожидание готовности MariaDB через `mariadb-admin ping`
- Импорт `server/db_installer/sql/login/*.sql` → затем `game/*.sql`
- Запуск `l2-login` и `l2-game`

### 7. Очистка
- После успешного развёртывания предлагает удалить `build/` и `source/`

---

## 📋 Требования

- **Linux** (Ubuntu / Debian — используются `apt-get`, `ss`)
- **Права root / sudo**
- **Docker Engine + плагин `docker compose`** (v2)
- **Свободное место:** ~10–15 ГБ (исходники + сборка + MySQL data)
- **Свободные порты:** по умолчанию `2106` и `7777`

---

## 📁 Структура после установки

```
/mnt/nvme/AppData/l2_essence/
├── docker-compose.yaml
├── mysql_data/              # данные MariaDB (persist)
├── server/
│   ├── game/                # GameServer + config/
│   ├── login/               # LoginServer + config/
│   ├── libs/                # LoginServer.jar, GameServer.jar
│   └── db_installer/        # SQL-скрипты
├── build/                   # временная (можно удалить)
└── source/                  # временная (можно удалить)
```

---

## 🎮 Управление после установки

```bash
cd /mnt/nvme/AppData/l2_essence   # путь из установки

# Логи
docker compose logs -f l2-login
docker compose logs -f l2-game

# Статус
docker compose ps

# Перезапуск
docker compose restart

# Остановка (данные БД сохраняются)
docker compose down

# ⚠️ Остановка с УДАЛЕНИЕМ данных БД
docker compose down -v
```

---

## 🛠️ Возможные проблемы

| Симптом | Решение |
|---|---|
| `permission denied` при запуске | Запускайте через `sudo ./deploy_l2.sh` |
| `docker: command not found` | `systemctl start docker && systemctl enable docker` |
| Порт занят | Выберите другой в интерактивном режиме |
| Не хватает места | `df -h` — проверьте монтирование диска |
| SQL-ошибка при повторном запуске | Скрипт рассчитан на **чистую установку**; для переустановки удалите `mysql_data/` |
| Клиенты вне LAN не коннектятся | Укажите публичный IP в поле «Внешний IP» (по умолчанию = локальный) |

---

## 📄 Лицензия

Проект распространяется под лицензией **MIT**. Сборки L2J Mobius лицензируются отдельно — см. [их репозиторий](https://gitlab.com/MobiusDevelopment/L2J_Mobius).

---

Если что-то не работает — открывайте [Issue](https://github.com/TheSith05/L2_auto_server/issues) 📬
