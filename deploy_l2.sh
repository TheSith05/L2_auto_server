#!/usr/bin/env bash
set -euo pipefail

GIT_URL="https://gitlab.com/MobiusDevelopment/L2J_Mobius.git"
JAVA_IMAGE="eclipse-temurin:27-jdk"
DB_PASS="root"
DB_NAME="l2jmobius"

# Цвета для консоли
C_GREEN='\033[1;32m'
C_BLUE='\033[94m'
C_YELLOW='\033[1;33m'
C_RED='\033[1;31m'
C_RESET='\033[0m'

# Хелпер для цветного ввода (вопрос зелёный, ответ синий)
ask() {
  local prompt="$1"
  local var_name="$2"
  local default_val="${3:-}"
  local input
  if [[ -n "$default_val" ]]; then
    printf "${C_GREEN}%s [%s]: ${C_BLUE}" "$prompt" "$default_val" >&2
  else
    printf "${C_GREEN}%s: ${C_BLUE}" "$prompt" >&2
  fi
  read -r input
  printf "${C_RESET}" >&2
  input="${input:-$default_val}"
  printf -v "$var_name" '%s' "$input"
}

# Хелпер для запуска долгих команд со спиннером
run_with_spinner() {
  local msg="$1"
  local log_file="$2"
  shift 2

  "$@" >"$log_file" 2>&1 &
  local pid=$!
  local spin='-\|/'
  local i=0

  while kill -0 "$pid" 2>/dev/null; do
    i=$(( (i + 1) % 4 ))
    printf "\r  ${C_GREEN}%s${C_RESET} ${C_BLUE}[%c]${C_RESET} " "$msg" "${spin:$i:1}"
    sleep 0.15
  done

  if wait "$pid"; then
    printf "\r  ${C_GREEN}%s${C_RESET} ${C_BLUE}[OK]${C_RESET} \n" "$msg"
  else
    printf "\r  ${C_RED}%s [ОШИБКА]${C_RESET}\n" "$msg"
    echo -e "${C_YELLOW}Последние 30 строк лога ($log_file):${C_RESET}"
    tail -n 30 "$log_file"
    exit 1
  fi
}

echo -e "${C_GREEN}==========================================${C_RESET}"
echo -e "${C_GREEN}   L2J Mobius Docker Auto-Deploy Script   ${C_RESET}"
echo -e "${C_GREEN}==========================================${C_RESET}"

# ==============================================================================
# 0. ПРОВЕРКА И УСТАНОВКА ЗАВИСИМОСТЕЙ
# ==============================================================================
echo -e "${C_GREEN}>>> Проверка необходимых компонентов...${C_RESET}"

check_and_install_apt() {
  local cmd="$1"
  local pkg="${2:-$1}"
  if command -v "$cmd" >/dev/null 2>&1; then
    echo -e "  ${C_BLUE}[OK]${C_RESET} $cmd установлен"
  else
    echo -e "  ${C_YELLOW}[!!]${C_RESET} $cmd не найден"
    if command -v apt-get >/dev/null 2>&1; then
      ask "       Установить $pkg автоматически (Ubuntu/Debian)? [y/N]" ANS "N"
      if [[ "$ANS" =~ ^[Yy]$ ]]; then
        apt-get update -qq && apt-get install -y -qq "$pkg"
        echo -e "  ${C_BLUE}[OK]${C_RESET} $pkg установлен"
      else
        echo -e "${C_RED}ОШИБКА: Без $cmd продолжение невозможно.${C_RESET}"
        exit 1
      fi
    else
      echo -e "${C_RED}ОШИБКА: Пакетный менеджер apt-get не найден. Установите '$pkg' вручную.${C_RESET}"
      exit 1
    fi
  fi
}

check_and_install_apt git
check_and_install_apt unzip

if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  echo -e "  ${C_BLUE}[OK]${C_RESET} docker и docker compose установлены"
else
  echo -e "  ${C_YELLOW}[!!]${C_RESET} docker или docker compose не найдены"
  ask "       Установить Docker через официальный скрипт (get.docker.com)? [y/N]" ANS "N"
  if [[ "$ANS" =~ ^[Yy]$ ]]; then
    curl -fsSL https://get.docker.com | sh
    systemctl enable --now docker
    echo -e "  ${C_BLUE}[OK]${C_RESET} Docker установлен и запущен"
  else
    echo -e "${C_RED}ОШИБКА: Установите Docker вручную и запустите скрипт снова.${C_RESET}"
    exit 1
  fi
fi

if ! docker info >/dev/null 2>&1; then
  echo -e "${C_RED}ОШИБКА: Демон Docker не запущен или не хватает прав (запустите скрипт через sudo).${C_RESET}"
  exit 1
fi
echo ""

# ==============================================================================
# 1. ВЫБОР ВЕТКИ И ХРОНИК (ВСЕ 37 ВЕРСИЙ ИЗ L2J_MOBIUS)
# ==============================================================================
REPOS_MAIN=(
  "L2J_Mobius_01.0_Ertheia"
  "L2J_Mobius_02.5_Underground"
  "L2J_Mobius_03.0_Helios"
  "L2J_Mobius_04.0_GrandCrusade"
  "L2J_Mobius_05.0_Salvation"
  "L2J_Mobius_06.0_Fafurion"
  "L2J_Mobius_07.0_PreludeOfWar"
  "L2J_Mobius_08.2_Homunculus"
  "L2J_Mobius_09.2_ReturnOfTheQueenAnt"
  "L2J_Mobius_10.3_MasterClass"
  "L2J_Mobius_11.3_Shinemaker"
  "L2J_Mobius_12.3_Superion"
  "L2J_Mobius_13.1_OrcVillage"
  "L2J_Mobius_13.2_WolfWaker"
  "L2J_Mobius_14.1_SamuraiCrow"
)

REPOS_LEGACY=(
  "L2J_Mobius_C1_HarbingersOfWar"
  "L2J_Mobius_C4_ScionsOfDestiny"
  "L2J_Mobius_CT_0_Interlude"
  "L2J_Mobius_CT_2.4_Epilogue"
  "L2J_Mobius_CT_2.6_HighFive"
)

REPOS_CLASSIC=(
  "L2J_Mobius_Classic_1.0"
  "L2J_Mobius_Classic_1.5_AgeOfSplendor"
  "L2J_Mobius_Classic_2.0_Saviors"
  "L2J_Mobius_Classic_2.5_Zaken"
  "L2J_Mobius_Classic_2.7_Antharas"
  "L2J_Mobius_Classic_2.9_SecretOfEmpire"
  "L2J_Mobius_Classic_2.9.5_Saviors"
  "L2J_Mobius_Classic_3.0_TheKamael"
  "L2J_Mobius_Classic_3.5_TalesUntold"
)

REPOS_ESSENCE=(
  "L2J_Mobius_Essence_04.2_DwellingOfSpirits"
  "L2J_Mobius_Essence_05.2_FrostLord"
  "L2J_Mobius_Essence_06.3_Crusader"
  "L2J_Mobius_Essence_07.3_SevenSigns"
  "L2J_Mobius_Essence_08.3_Guardians"
  "L2J_Mobius_Essence_09.1_Warg"
  "L2J_Mobius_Essence_09.2_RoseVain"
  "L2J_Mobius_Essence_10.1_SamuraiCrow"
)

echo -e "${C_GREEN}Выберите категорию хроник:${C_RESET}"
PS3=$'\033[1;32mВведите номер категории: \033[94m'
select CATEGORY in \
  "Main (Ertheia -> SamuraiCrow)" \
  "Legacy (C1 -> HighFive)" \
  "Classic (1.0 -> TalesUntold)" \
  "Essence (DwellingOfSpirits -> SamuraiCrow)"; do
  printf "${C_RESET}"
  case "$REPLY" in
    1) SELECTED_LIST=("${REPOS_MAIN[@]}"); break ;;
    2) SELECTED_LIST=("${REPOS_LEGACY[@]}"); break ;;
    3) SELECTED_LIST=("${REPOS_CLASSIC[@]}"); break ;;
    4) SELECTED_LIST=("${REPOS_ESSENCE[@]}"); break ;;
    *) echo -e "${C_RED}Неверный выбор, введите число от 1 до 4.${C_RESET}" ;;
  esac
done

echo -e "\n${C_GREEN}Выберите версию сборки:${C_RESET}"
PS3=$'\033[1;32mВведите номер версии: \033[94m'
select REPO_DIR in "${SELECTED_LIST[@]}"; do
  printf "${C_RESET}"
  if [[ -n "${REPO_DIR:-}" ]]; then
    echo -e "Выбрано: ${C_BLUE}$REPO_DIR${C_RESET}"
    break
  else
    echo -e "${C_RED}Неверный выбор, введите номер из списка.${C_RESET}"
  fi
done
echo ""

# ==============================================================================
# 2. ВВОД ПАРАМЕТРОВ, ВАЛИДАЦИЯ ПУТИ, СЕТИ И ПОРТОВ
# ==============================================================================
while true; do
  ask "Базовый путь на сервере" BASE_PATH "/mnt/nvme/AppData"
  BASE_PATH="${BASE_PATH//\\//}"
  BASE_PATH=$(echo "$BASE_PATH" | sed 's|//*|/|g; s|/$||')

  if [[ "$BASE_PATH" != /* || "$BASE_PATH" == "/" ]]; then
    echo -e "${C_RED}ОШИБКА: Укажите полный путь от корня, начинающийся с '/' (например: /mnt/nvme/AppData).${C_RESET}"
    continue
  fi

  if [[ ! -d "$BASE_PATH" ]]; then
    echo -e "${C_YELLOW}ВНИМАНИЕ: Папка '$BASE_PATH' не существует.${C_RESET}"
    ask "Создать её? (убедитесь, что диск примонтирован, иначе создастся на системном) [y/N]" CREATE_DIR "N"
    [[ "$CREATE_DIR" =~ ^[Yy]$ ]] || continue
    mkdir -p "$BASE_PATH"
  fi

  DISK_INFO=$(df -h "$BASE_PATH" | awk 'NR==2 {print "Диск: "$1" | Свободно: "$4" | Точка монтирования: "$6}')
  echo -e "  -> ${C_BLUE}$DISK_INFO${C_RESET}"
  break
done

# Проверка конечной папки назначения
while true; do
  ask "Название папки проекта" FOLDER_NAME "l2_essence"
  PROJECT_DIR="${BASE_PATH}/${FOLDER_NAME}"

  if [[ -d "$PROJECT_DIR" ]]; then
    echo -e "${C_YELLOW}ВНИМАНИЕ: Конечная папка '$PROJECT_DIR' уже существует!${C_RESET}"
    ask "Продолжить установку в неё (существующие файлы могут быть перезаписаны)? [y/N]" USE_EXISTING_DIR "N"
    [[ "$USE_EXISTING_DIR" =~ ^[Yy]$ ]] && break
  else
    echo -e "  -> Будет создана новая папка: ${C_BLUE}$PROJECT_DIR${C_RESET}"
    break
  fi
done

# Проверка наличия Docker-сети / проекта
while true; do
  ask "Название Docker-проекта и сети" DOCKER_NET "l2_esse_dock"

  NET_EXISTS=$(docker network ls --format '{{.Name}}' | grep -qx "$DOCKER_NET" && echo "yes" || echo "no")
  CONT_EXISTS=$(docker ps -a --format '{{.Names}}' | grep -qE "^${DOCKER_NET}-(db|login|game)$" && echo "yes" || echo "no")

  if [[ "$NET_EXISTS" == "yes" || "$CONT_EXISTS" == "yes" ]]; then
    echo -e "${C_YELLOW}ВНИМАНИЕ: Docker-сеть или контейнеры с именем '$DOCKER_NET' уже существуют!${C_RESET}"
    ask "Всё равно использовать это имя (может вызвать конфликт)? [y/N]" USE_EXISTING_NET "N"
    [[ "$USE_EXISTING_NET" =~ ^[Yy]$ ]] && break
  else
    echo -e "  -> Имя сети и проекта свободно: ${C_BLUE}$DOCKER_NET${C_RESET}"
    break
  fi
done

echo -e "\n${C_YELLOW}Подсказка:${C_RESET} Вы можете запустить несколько серверов L2 на одной машине в разных контейнерах,"
echo -e "           указав для каждого отдельный IP и порты (настройки зафиксируются в docker-compose.yaml)."

ask "Локальный IP сервера" LOCAL_IP "192.168.1.100"
ask "Внешний IP (Enter = использовать локальный $LOCAL_IP)" EXT_IP "$LOCAL_IP"

ask "Привязать порты строго к IP ${LOCAL_IP}? (Нужно, если будет несколько серверов одновременно) [y/N]" BIND_TO_IP "N"
if [[ "$BIND_TO_IP" =~ ^[Yy]$ ]]; then
  BIND_PREFIX="${LOCAL_IP}:"
else
  BIND_PREFIX=""
fi

is_port_busy() {
  local port="$1"
  if command -v ss >/dev/null 2>&1; then
    ss -tuln | grep -qE "[:.]${port}[[:space:]]"
  else
    docker ps --format '{{.Ports}}' | grep -qE ":${port}->"
  fi
}

ask_port() {
  local name="$1"
  local default_port="$2"
  local chosen_port

  if is_port_busy "$default_port"; then
    echo -e "  ${C_YELLOW}[!!] Порт ${name} (${default_port}) уже ЗАНЯТ!${C_RESET}" >&2
  else
    echo -e "  ${C_BLUE}[OK]${C_RESET} Порт ${name} (${default_port}) свободен." >&2
  fi

  while true; do
    ask "       Оставить ${default_port} (Enter) или ввести другой" chosen_port "$default_port"

    if ! [[ "$chosen_port" =~ ^[0-9]+$ ]] || (( chosen_port < 1 || chosen_port > 65535 )); then
      echo -e "       ${C_RED}ОШИБКА: Порт должен быть числом от 1 до 65535.${C_RESET}" >&2
      continue
    fi

    if is_port_busy "$chosen_port"; then
      ask "       Порт ${chosen_port} занят. Всё равно использовать? [y/N]" FORCE_PORT "N"
      [[ "$FORCE_PORT" =~ ^[Yy]$ ]] && { echo "$chosen_port"; return; }
    else
      echo "$chosen_port"
      return
    fi
  done
}

echo ""
LOGIN_PORT=$(ask_port "LoginServer" "2106")
GAME_PORT=$(ask_port "GameServer" "7777")

SOURCE_DIR="${PROJECT_DIR}/source"
BUILD_DIR="${PROJECT_DIR}/build"
SERVER_DIR="${PROJECT_DIR}/server"

mkdir -p "$SOURCE_DIR" "$BUILD_DIR" "$SERVER_DIR"

# ==============================================================================
# 3. СКАЧИВАНИЕ ИСХОДНИКОВ
# ==============================================================================
echo -e "\n${C_GREEN}>>> [1/6] Скачивание $REPO_DIR из GitLab...${C_RESET}"
cd "$SOURCE_DIR"
if [[ ! -d ".git" ]]; then
  git clone --depth 1 --filter=blob:none --sparse "$GIT_URL" .
fi
git sparse-checkout set "$REPO_DIR"

# ==============================================================================
# 4. КОМПИЛЯЦИЯ В КОНТЕЙНЕРЕ (СО СПИННЕРОМ)
# ==============================================================================
echo -e "\n${C_GREEN}>>> [2/6] Компиляция через Ant в контейнере ($JAVA_IMAGE)...${C_RESET}"
run_with_spinner "Установка Ant, компиляция и сборка архива (обычно 30-60 сек)..." "/tmp/l2_build_${DOCKER_NET}.log" \
  docker run --rm \
    -v "${SOURCE_DIR}/${REPO_DIR}:/workspace" \
    -v "${BUILD_DIR}:/build" \
    -w /workspace \
    "$JAVA_IMAGE" \
    sh -c "DEBIAN_FRONTEND=noninteractive apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends ant && ant -f build.xml"

# ==============================================================================
# 5. РАСПАКОВКА АРХИВА В ПАПКУ SERVER (СО СПИННЕРОМ)
# ==============================================================================
echo -e "\n${C_GREEN}>>> [3/6] Распаковка собранного сервера в $SERVER_DIR...${C_RESET}"
ZIP_FILE=$(find "$BUILD_DIR" "${SOURCE_DIR}/${REPO_DIR}" -maxdepth 3 -type f -name "*.zip" | head -n 1 || true)

if [[ -z "$ZIP_FILE" ]]; then
  echo -e "${C_RED}ОШИБКА: ZIP-архив после компиляции не найден!${C_RESET}"
  exit 1
fi

echo -e "Найден архив: ${C_BLUE}$ZIP_FILE${C_RESET}"
run_with_spinner "Распаковка архива..." "/tmp/l2_unzip_${DOCKER_NET}.log" \
  unzip -qo "$ZIP_FILE" -d "$SERVER_DIR"

if [[ ! -d "${SERVER_DIR}/game" && -d "${SERVER_DIR}/build/game" ]]; then
  mv "${SERVER_DIR}/build/"* "$SERVER_DIR/"
  rmdir "${SERVER_DIR}/build"
fi

# ==============================================================================
# 6. НАСТРОЙКА КОНФИГОВ (INI + ipconfig.xml)
# ==============================================================================
echo -e "\n${C_GREEN}>>> [4/6] Настройка конфигов...${C_RESET}"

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
JDBC_URL_ESC="${JDBC_URL//&/\\&}"

if [[ -n "$GAME_SERVER_INI" ]]; then
  sed -i 's|^LoginHost\s*=.*|LoginHost = l2-login|' "$GAME_SERVER_INI"
  sed -i "s|^GameserverPort\s*=.*|GameserverPort = ${GAME_PORT}|" "$GAME_SERVER_INI"
fi

if [[ -n "$LOGIN_SERVER_INI" ]]; then
  sed -i 's|^LoginHostname\s*=.*|LoginHostname = 0.0.0.0|' "$LOGIN_SERVER_INI"
fi

for DB_INI in "$GAME_DB_INI" "$LOGIN_DB_INI"; do
  if [[ -n "$DB_INI" ]]; then
    sed -i "s|^URL\s*=.*|URL = ${JDBC_URL_ESC}|" "$DB_INI"
    sed -i "s|^Password\s*=.*|Password = ${DB_PASS}|" "$DB_INI"
  fi
done

cat > "${GAME_CFG}/ipconfig.xml" <<EOF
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
# 7. ГЕНЕРАЦИЯ DOCKER-COMPOSE.YAML
# ==============================================================================
echo -e "\n${C_GREEN}>>> [5/6] Создание docker-compose.yaml...${C_RESET}"

cat > "${PROJECT_DIR}/docker-compose.yaml" <<EOF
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
    healthcheck:
      test: ["CMD", "mariadb-admin", "ping", "-h", "127.0.0.1", "-u", "root", "-p${DB_PASS}"]
      interval: 5s
      timeout: 5s
      retries: 10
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
      l2-db:
        condition: service_healthy
    ports:
      - "${BIND_PREFIX}${LOGIN_PORT}:2106"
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
      l2-db:
        condition: service_healthy
      l2-login:
        condition: service_started
    ports:
      - "${BIND_PREFIX}${GAME_PORT}:${GAME_PORT}"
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
# 8. ЗАПУСК БД, ОЖИДАНИЕ, ИМПОРТ SQL И ЗАПУСК СЕРВЕРА
# ==============================================================================
echo -e "\n${C_GREEN}>>> [6/6] Запуск MariaDB и импорт таблиц...${C_RESET}"
cd "$PROJECT_DIR"
docker compose up -d l2-db

printf "${C_GREEN}Ожидание готовности MariaDB${C_RESET}"
until docker compose exec -T l2-db mariadb -h 127.0.0.1 -u root -p"${DB_PASS}" -e "USE ${DB_NAME}; SELECT 1;" >/dev/null 2>&1; do
  printf "${C_BLUE}.${C_RESET}"
  sleep 2
done
echo -e " ${C_BLUE}Готово!${C_RESET}"

TABLE_COUNT=$(docker compose exec -T l2-db mariadb -h 127.0.0.1 -u root -p"${DB_PASS}" -Nse "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}';" | tr -d '[:space:]')
if [[ "${TABLE_COUNT:-0}" -eq 0 ]]; then
  run_with_spinner "Импорт SQL-файлов (login и game)..." "/tmp/l2_sql_${DOCKER_NET}.log" \
    docker compose exec -T l2-db sh -c "
      for f in /sql/sql/login/*.sql /sql/sql/game/*.sql; do
        [ -e \"\$f\" ] || continue
        mariadb -h 127.0.0.1 -u root -p${DB_PASS} ${DB_NAME} < \"\$f\"
      done
    "
else
  echo -e "База уже содержит таблицы (${C_BLUE}$TABLE_COUNT шт.${C_RESET}), импорт SQL пропущен."
fi

echo -e "${C_GREEN}Запуск LoginServer и GameServer...${C_RESET}"
docker compose up -d l2-login l2-game

# ==============================================================================
# 9. ОЧИСТКА ВРЕМЕННЫХ ПАПОК
# ==============================================================================
echo ""
ask "Удалить папку build ($BUILD_DIR)? [y/N]" DEL_BUILD "N"
if [[ "$DEL_BUILD" =~ ^[Yy]$ ]]; then
  rm -rf "$BUILD_DIR"
  echo -e "  ${C_BLUE}[OK]${C_RESET} Папка build удалена."
fi

ask "Удалить папку source ($SOURCE_DIR)? [y/N]" DEL_SOURCE "N"
if [[ "$DEL_SOURCE" =~ ^[Yy]$ ]]; then
  rm -rf "$SOURCE_DIR"
  echo -e "  ${C_BLUE}[OK]${C_RESET} Папка source удалена."
fi

echo -e "\n${C_GREEN}==========================================${C_RESET}"
echo -e "Готово! Сервер развернут в: ${C_BLUE}$PROJECT_DIR${C_RESET}"
echo -e "Порты: ${C_BLUE}Login=${BIND_PREFIX}${LOGIN_PORT} | Game=${BIND_PREFIX}${GAME_PORT}${C_RESET}"
echo -e "Логи можно смотреть командами:"
echo -e "  ${C_BLUE}cd $PROJECT_DIR${C_RESET}"
echo -e "  ${C_BLUE}docker compose logs -f l2-login${C_RESET}"
echo -e "  ${C_BLUE}docker compose logs -f l2-game${C_RESET}"
echo -e "${C_GREEN}==========================================${C_RESET}"
