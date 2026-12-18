# Практическая работа № 6. Мониторинг приложения и Mattermost

Ветка monitoring использует отдельный проект Compose prz6. Данные Prometheus и Grafana находятся в именованных томах. На Mac метрики node_exporter относятся к виртуальной машине Linux Docker Desktop. Внешние сети myapp_default и prz4-mattermost-net принадлежат существующим приложениям. Сервис myapp занимает порт 3000, поэтому Grafana доступна на 3001. Ветка release и Nexus для развёртывания не нужны.

## Где смотреть

- [Prometheus Targets](http://localhost:9090/targets) — prometheus, node, cadvisor, postgres.
- [Node Exporter Full](http://localhost:3001/d/node6/node-exporter-full) — шаблон [1860](https://grafana.com/grafana/dashboards/1860/).
- [cAdvisor Docker Insights](http://localhost:3001/d/docker6/cadvisor-docker-insights) — [19908](https://grafana.com/grafana/dashboards/19908/). В каталоге [11003](https://grafana.com/grafana/dashboards/11003/) относится к Metasploit. На графиках RAM и CPU видны контейнеры обоих проектов.
- [PostgreSQL Database](http://localhost:3001/d/pg6/postgresql-database) — адаптация [9628](https://grafana.com/grafana/dashboards/9628/). Первые панели показывают доступность и подключения к myapp.
- [Оповещения](http://localhost:8065/prz4/channels/ops-alerts) — закрытый канал локальной команды PR4. Grafana отправляет сообщения через Slack-совместимый incoming webhook Mattermost. Секретный URL хранится в контактной точке Mattermost, не в Git.

## Запуск на учебном Mac

Запущены Docker Desktop, myapp-app-1, myapp-db-1 и стек PR4. В PostgreSQL создана роль exporter с pg_read_all_stats и default_transaction_read_only=on. Каталог PR6_HOME (по умолчанию ~/Documents/Codex/prz6-runtime) содержит закрытый .env с PG_EXPORTER_PASSWORD и GRAFANA_PASSWORD. Раннер копирует туда только конфигурацию. Смена ветки в рабочем каталоге раннера не удаляет конфигурацию работающего мониторинга.

Из корня ветки выполните:

```bash
bash monitoring/ci.sh validate
bash monitoring/ci.sh deploy
bash monitoring/ci.sh verify
```

При push в monitoring те же действия выполняет self-hosted раннер. Проверки включают четыре цели, наличие метрик обоих проектов, доступность PostgreSQL, Grafana и три конкретных UID дашбордов. Повторный деплой сохраняет историю. При удалении тома Grafana потребуется заново задать контактную точку и маршрут уведомлений.

## Как читать сигнал

Сбор метрик идёт каждые 15 секунд. Метрика up проверяет HTTP-ответ экспортера. При остановке базы сам экспортер продолжает отвечать. Реальную потерю подключения показывает pg_up = 0, а правило записи postgres_up дублирует это значение для совместимости с заданием. Grafana проверяет up и pg_up каждые 20 секунд, ждёт 30 секунд устойчивого сбоя и отправляет FIRING. После восстановления приходит RESOLVED.
