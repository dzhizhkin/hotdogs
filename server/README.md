# Кооп-сервер Hotdogs

Worker `hotdogs-race` в том же аккаунте Cloudflare, где работает сервер Snowy Evening `hotdogs-coop`. У каждой комнаты отдельный SQLite Durable Object. Клиенты подключаются через WebSocket. Ведущий запускает режимы, а при его выходе управление переходит следующему игроку. Сервер обрабатывает финиш, толчки и правила картошки. Клиенты передают позиции, рассчитанные локальной физикой.

## Проверка и публикация

В `server/` запустите `npm ci`, `npm run typecheck` и `npm run dev -- --port 8799`. В другом терминале запустите `npm run smoke -- http://127.0.0.1:8799`.

Для локальной проверки игры задайте `HOTDOGS_COOP_URL=http://127.0.0.1:8799`. Обычные сборки используют `DEFAULT_URL` из `scripts/net.gd`.

Релиз GitHub Actions сначала проверяет и публикует Worker. Для деплоя в репозитории нужны `CLOUDFLARE_API_TOKEN` с доступом Workers Scripts Edit и `CLOUDFLARE_ACCOUNT_ID` существующего аккаунта. Публикация клиентских сборок ждёт успешной проверки сервера.

## Протокол

- `GET /health` возвращает имя сервиса и версию протокола.
- `POST /rooms` резервирует четырёхсимвольный код и выдаёт одноразовый `ticket` на 60 секунд.
- `GET /rooms/:code/ws?name=...` открывает сокет. Создатель передаёт `ticket` при первом подключении. Остальные подключаются по коду. В комнате до восьми игроков. Через 60 секунд после отключения последнего игрока комната удаляется.

Сообщения WebSocket передаются в JSON. Клиент получает `welcome` с ID, составом комнаты и текущим матчем. `players` и `left` обновляют состав и ID ведущего. Участники, подключившиеся во время раунда картошки, наблюдают до следующего запуска.

| Клиент → сервер | Поля |
| --- | --- |
| `ping` | `sent` |
| `start` | `mode` (0 — гонка, 1 — картошка) |
| `restart`, `end` | — |
| `state` | `state` = `[[x,y,z], heading, pace, onFloor, eligible, seed, time]` |
| `shove`, `finish` | `seed` текущего матча |
| `pass` | `seed`, `round`, `attempt`, `target`, `view` (время отображённой позиции цели), `state` |

| Сервер → клиент | Поля |
| --- | --- |
| `welcome`, `start` | `leader`, `players`, `seed`, `started`, `mode`, `fry?`; при входе также `id`, `now` |
| `players`, `left` | `leader`, `players`; при выходе также `id` |
| `states` | `states`: пары `[id, state]` |
| `windup`, `hit` | `id`, `target`, `direction`; при попадании также `position` |
| `fry`, `pass_result` | `fry` или `attempt`, `result` |
| `winner`, `end` | При финише `id`, `nick`, `time` |
| `pong` | `sent`, `now` |
| `error` | `error`: `not_found`, `full` или `bad_name` |
