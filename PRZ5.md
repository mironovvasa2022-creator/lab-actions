# Практическая работа № 5. Пакет syspulse

[Workflow](.github/workflows/publish-deb.yml) запускается при push в release на self-hosted раннере из практики № 3. На Mac должны работать Docker Desktop, раннер и Nexus. Если контейнер остановлен, выполните `docker start nexus`.

1. Go 1.21 собирает [утилиту](main.go) с CGO_ENABLED=0 под Linux amd64. readelf проверяет архитектуру и отсутствие динамического загрузчика.
2. [Скрипт упаковки](ci/package.sh) берёт версию из main.go и создаёт DEBIAN/control. Фиксированная дата SOURCE_DATE_EPOCH исключает время сборки из архива.
3. Раннер отправляет .deb через HTTP POST в hosted APT syspulse. В Docker-сети prz5 адрес и реквизиты берутся из NEXUS_HOST, NEXUS_USER и NEXUS_PASSWORD в GitHub Secrets. Политика ALLOW разрешает повторную публикацию.
4. [Проверка](ci/verify.sh) ждёт обновления индекса и устанавливает пакет в новом ubuntu:22.04 для amd64. APT проверяет подпись InRelease по [открытому ключу](syspulse.asc). Проверяются версия dpkg и вывод syspulse --version.
5. Артефакт syspulse-deb хранится в Actions 7 дней. Для повтора выберите Re-run all jobs.

На ноутбуке доступны [Nexus](http://localhost:8081/), [подписанный индекс](http://localhost:8081/repository/syspulse/dists/stable/InRelease) и [список пакетов](http://localhost:8081/repository/syspulse/dists/stable/main/binary-amd64/Packages). Данные Nexus хранятся в томе prz5-nexus-data.
