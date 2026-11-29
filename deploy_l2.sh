#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# 0. ПРОВЕРКА ЗАВИСИМОСТЕЙ
# ==============================================================================
MISSING=()

for cmd in git unzip docker; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    MISSING+=("$cmd")
  fi
done

if command -v docker >/dev/null 2>&1; then
  if ! docker compose version >/dev/null 2>&1; then
    MISSING+=("docker-compose-plugin")
  elif ! docker info >/dev/null 2>&1; then
    echo "ОШИБКА: Docker установлен, но не запущен (или нет прав — запустите с sudo)."
    exit 1
  fi
fi

if [[ ${#MISSING[@]} -gt 0 ]]; then
  echo "ОШИБКА: Не найдены обязательные компоненты: ${MISSING[*]}"
  echo "Для Ubuntu/Debian установите их командой:"
  echo "  sudo apt update && sudo apt install -y ${MISSING[*]}"
  exit 1
fi

# ==============================================================================
# 1. НАСТРОЙКА СПИСКА ХРОНИК (сюда добавляйте свои папки из L2J_Mobius)
# ==============================================================================
REPOS=(
  "L2J_Mobius_Essence_07.3_SevenSigns"
  "L2J_Mobius_CT_2.6_HighFive"
  "L2J_Mobius_C6_Interlude"
  "L2J_Mobius_Classic_3.0_TheKamael"
)

GIT_URL="https://gitlab.com/MobiusDevelopment/L2J_Mobius.git"
JAVA_IMAGE="eclipse-temurin:27-jdk"
DB_PASS="root"
DB_NAME="l2jmobius"

echo "=========================================="
echo "   L2J Mobius Docker Auto-Deploy Script   "
echo "=========================================="

# Выбор репозитория
echo "Выберите сборку для скачивания:"
select REPO_DIR in "${REPOS[@]}"; do
  if [[ -n "${REPO_DIR:-}" ]]; then
    echo "Выбрано: $REPO_DIR"
    break
  else
    echo "Неверный выбор, введите номер из списка."
  fi
done

# Ввод параметров
read -rp "Базовый путь на сервере [/mnt/nvme/AppData]: " BASE_PATH
BASE_PATH="${BASE_PATH:-/mnt/nvme/AppData}"
BASE_PATH="${BASE_PATH%/}" # убираем лишний слэш в конце

read -rp "Название папки проекта [l2_essence]: " FOLDER_NAME
FOLDER_NAME="${FOLDER_NAME:-l2_essence}"

read -rp "Название Docker-проекта и сети [l2_esse_dock]: " DOCKER_NET
DOCKER_NET="${DOCKER_NET:-l2_esse_dock}"

read -rp "Локальный IP сервера [192.168.1.100]: " LOCAL_IP
LOCAL_IP="${LOCAL_IP:-192.168.1.100}"

read -rp "Внешний IP (Enter = использовать локальный $LOCAL_IP): " EXT_IP
EXT_IP="${EXT_IP:-$LOCAL_IP}"

PROJECT_DIR="${BASE_PATH}/${FOLDER_NAME}"
SOURCE_DIR="${PROJECT_DIR}/source"
BUILD_DIR="${PROJECT_DIR}/build"
SERVER_DIR="${PROJECT_DIR}/server"

mkdir -p "$SOURCE_DIR" "$BUILD_DIR" "$SERVER_DIR"

# ==============================================================================
# 2. СКАЧИВАНИЕ ИСХОДНИКОВ (Bash ждет завершения каждой команды автоматически)
# ==============================================================================
echo -e "\n>>> [1/6] Скачивание $REPO_DIR из GitLab..."
cd "$SOURCE_DIR"
if [[ ! -d ".git" ]]; then
  git clone --depth 1 --filter=blob:none --sparse "$GIT_URL" .
fi
git sparse-checkout set "$REPO_DIR"

# ==============================================================================
# 3. КОМПИЛЯЦИЯ В КОНТЕЙНЕРЕ
# ==============================================================================
echo -e "\n>>> [2/6] Компиляция через Ant в контейнере ($JAVA_IMAGE)..."
docker run --rm \
  -v "${SOURCE_DIR}/${REPO_DIR}:/workspace" \
  -v "${BUILD_DIR}:/build" \
  -w /workspace \
  "$JAVA_IMAGE" \
  sh -c "apt-get update && apt-get install -y ant && ant -f build.xml"

# ==============================================================================
# 4. РАСПАКОВКА АРХИВА В ПАПКУ SERVER
# ==============================================================================
echo -e "\n>>> [3/6] Распаковка собранного сервера в $SERVER_DIR..."
# Ищем zip сначала в /build, а если ant положил его внутрь source — берем оттуда
ZIP_FILE=$(find "$BUILD_DIR" "${SOURCE_DIR}/${REPO_DIR}" -maxdepth 2 -type f -name "*.zip" | head -n 1 || true)

if [[ -z "$ZIP_FILE" ]]; then
  echo "ОШИБКА: ZIP-архив после компиляции не найден!"
  exit 1
fi

echo "Найден архив: $ZIP_FILE"
unzip -qo "$ZIP_FILE" -d "$SERVER_DIR"

# Если внутри архива была корневая папка (например, build/), можно поднять файлы на уровень выше:
if [[ ! -d "${SERVER_DIR}/game" && -d "${SERVER_DIR}/build/game" ]]; then
  mv "${SERVER_DIR}/build/"* "$SERVER_DIR/"
  rmdir "${SERVER_DIR}/build"
fi

# ==============================================================================
# 5. НАСТРОЙКА КОНФИГОВ (INI + ipconfig.xml)
# ==============================================================================
echo -e "\n>>> [4/6] Настройка конфигов..."

# Хелпер для поиска файла без учета регистра (в Linux Server.ini != server.ini)
find_cfg() {
  find "$1" -maxdepth 1 -iname "$2" | head -n 1
}

GAME_CFG="${SERVER_DIR}/game/config"
LOGIN_CFG="${SERVER_DIR}/login/config"

GAME_SERVER_INI=$(find_cfg "$GAME_CFG" "server.ini")
GAME_DB_INI=$(find_cfg "$GAME_CFG" "database.ini")
LOGIN_SERVER_INI=$(find_cfg "$LOGIN_CFG" "loginserver.ini")
[[ -z "$LOGIN_SERVER_INI" ]] && LOGIN_SERVER_INI=$(find_cfg "$LOGIN_CFG" "server.ini")
LOGIN_DB_INI=$(find_cfg "$LOGIN_CFG" "database.ini")

JDBC_URL="jdbc:mysql://l2-db:3306/${DB_NAME}?useUnicode=true&characterEncoding=utf-8&useSSL=false&allowPublicKeyRetrieval=true"

# 1) Game Server.ini: LoginHost
if [[ -n "$GAME_SERVER_INI" ]]; then
  sed -i 's|^LoginHost\s*=.*|LoginHost = l2-login|' "$GAME_SERVER_INI"
fi

# 2) Login Server.ini: LoginHostname
if [[ -n "$LOGIN_SERVER_INI" ]]; then
  sed -i 's|^LoginHostname\s*=.*|LoginHostname = 0.0.0.0|' "$LOGIN_SERVER_INI"
fi

# 3) Database.ini (Game и Login)
for DB_INI in "$GAME_DB_INI" "$LOGIN_DB_INI"; do
  if [[ -n "$DB_INI" ]]; then
    sed -i "s|^URL\s*=.*|URL = ${JDBC_URL}|" "$DB_INI"
    sed -i "s|^Password\s*=.*|Password = ${DB_PASS}|" "$DB_INI"
  fi
done

# 4) ipconfig.xml
cat <<EOF > "${GAME_CFG}/ipconfig.xml"
<?xml version="1.0" encoding="UTF-8"?>
<gameserver address="${EXT_IP}" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:noNamespaceSchemaLocation="../data/xsd/ipconfig.xsd">
    <!-- Локальный адрес внутри контейнера -->
    <define subnet="127.0.0.0/8" address="127.0.0.1" />
    <!-- Домашняя локальная сеть -->
    <define subnet="192.168.0.0/16" address="${LOCAL_IP}" />
    <define subnet="172.16.0.0/12" address="${LOCAL_IP}" />
    <define subnet="10.0.0.0/8" address="${LOCAL_IP}" />
</gameserver>
EOF

# ==============================================================================
# 6. ГЕНЕРАЦИЯ DOCKER-COMPOSE.YAML
# ==============================================================================
echo -e "\n>>> [5/6] Создание docker-compose.yaml..."

cat <<EOF > "${PROJECT_DIR}/docker-compose.yaml"
name: ${DOCKER_NET}

services:
  l2-db:
    image: mariadb:11.4
    container_name: ${DOCKER_NET}-db
    restart: unless-stopped
    environment:
      MARIADB_ROOT_PASSWORD: ${DB_PASS}
      MARIADB_DATABASE: ${DB_NAME}
    volumes:
      - ./mysql_data:/var/lib/mysql
      - ./server/db_installer:/sql
    networks:
      l2-net:
        aliases:
          - l2-db

  l2-login:
    image: ${JAVA_IMAGE}
    container_name: ${DOCKER_NET}-login
    restart: unless-stopped
    working_dir: /server/login
    depends_on:
      - l2-db
    ports:
      - "2106:2106"
    volumes:
      - ./server:/server
    command: java -Dfile.encoding=UTF-8 -Xmx256m -jar ../libs/LoginServer.jar
    networks:
      l2-net:
        aliases:
          - l2-login

  l2-game:
    image: ${JAVA_IMAGE}
    container_name: ${DOCKER_NET}-game
    restart: unless-stopped
    working_dir: /server/game
    depends_on:
      - l2-db
      - l2-login
    ports:
      - "7777:7777"
    volumes:
      - ./server:/server
    command: java -Dfile.encoding=UTF-8 -Xmx4G -jar ../libs/GameServer.jar
    networks:
      l2-net:
        aliases:
          - l2-game

networks:
  l2-net:
    name: ${DOCKER_NET}
    driver: bridge
EOF

# ==============================================================================
# 7. ЗАПУСК БД, ОЖИДАНИЕ, ИМПОРТ SQL И ЗАПУСК СЕРВЕРА
# ==============================================================================
echo -e "\n>>> [6/6] Запуск MariaDB и импорт таблиц..."
cd "$PROJECT_DIR"
docker compose up -d l2-db

echo -n "Ожидание готовности MariaDB"
until docker compose exec -T l2-db mariadb-admin ping -h localhost -u root -p"${DB_PASS}" --silent >/dev/null 2>&1; do
  echo -n "."
  sleep 2
done
echo " Готово!"

echo "Импорт SQL-файлов (login и game)..."
docker compose exec -T l2-db sh -c "
  for f in /sql/sql/login/*.sql /sql/sql/game/*.sql; do
    [ -e \"\$f\" ] || continue
    mariadb -u root -p${DB_PASS} ${DB_NAME} < \"\$f\"
  done
"

echo "Запуск LoginServer и GameServer..."
docker compose up -d l2-login l2-game

# ==============================================================================
# 8. ОЧИСТКА ВРЕМЕННЫХ ПАПОК
# ==============================================================================
echo ""
read -rp "Удалить папку build ($BUILD_DIR)? [y/N]: " DEL_BUILD
if [[ "$DEL_BUILD" =~ ^[Yy]$ ]]; then
  rm -rf "$BUILD_DIR"
  echo "Папка build удалена."
fi

read -rp "Удалить папку source ($SOURCE_DIR)? [y/N]: " DEL_SOURCE
if [[ "$DEL_SOURCE" =~ ^[Yy]$ ]]; then
  rm -rf "$SOURCE_DIR"
  echo "Папка source удалена."
fi

echo -e "\n=========================================="
echo "Готово! Логи можно смотреть командами:"
echo "  cd $PROJECT_DIR"
echo "  docker compose logs -f l2-login"
echo "  docker compose logs -f l2-game"
echo "=========================================="
