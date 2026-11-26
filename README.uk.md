# Solomon integrations

[English](README.md)

Підключає [Solomon](https://github.com/Roholevs/solomon-cli), безкоштовний локальний запускач
AI-моделей, до асистентів для програмування, якими ви вже користуєтесь: **Claude Code, Codex,
OpenCode, Cursor і Claude Desktop** (а для Continue та Cline показує готові налаштування).
Одне прохання до асистента встановлює CLI `solomon`, дає вибрати моделі, реєструє Solomon в
інструменті й надалі оновлює CLI.

Усе працює на вашому комп'ютері. Скрипти не надсилають телеметрії; мережеві запити йдуть лише
на GitHub (перевірка й завантаження релізу) і, тільки коли ви просите завантажити модель, на
Hugging Face.

## Встановлення

### Попросіть асистента (рекомендовано)

Головна частина — **скіл `solomon-setup`** (`skills/solomon-setup/`): `SKILL.md` і скрипт, який
він запускає. У Claude Code або Codex скажіть:

> Встанови скіл solomon-setup з github.com/Roholevs/solomon-integrations і налаштуй Solomon.

або скопіюйте теку самі й просто скажіть «налаштуй Solomon»:

| Асистент | Куди скопіювати `skills/solomon-setup` (і `skills/solomon-local`) |
|---|---|
| Claude Code | `~/.claude/skills/` |
| Codex | `~/.agents/skills/` |

Далі асистент іде кроками зі скіла: перевіряє систему, встановлює CLI (з перевіркою
контрольної суми), показує ваші моделі й питає, яку взяти для **коду**, а яку для **чату**,
реєструє Solomon у собі, перевіряє роботу й просить почати нову сесію. Перед кожною зміною
конфігурації та перед великим завантаженням він питає дозволу. Пізніше «онови Solomon»,
«зміни модель для чату» чи «видали Solomon» працюють через той самий скіл.

### Плагін Claude Code

```
/plugin marketplace add Roholevs/solomon-integrations
/plugin install solomon@solomon-integrations
```

Плагін містить MCP-сервер, обидва скіли, субагента `solomon-coder` і хук SessionStart, що
тримає CLI актуальним. Після встановлення один раз попросіть «налаштуй Solomon», щоб
встановити CLI й вибрати моделі (сам плагін CLI не завантажує).

### Скрипт (термінал)

Завантажте, перегляньте, запустіть. Не передавайте його в shell через конвеєр:

```bash
git clone https://github.com/Roholevs/solomon-integrations
cd solomon-integrations
less install.sh skills/solomon-setup/scripts/solomon-setup.sh   # що саме він робить
./install.sh                 # інтерактивно; питає перед кожною зміною
```

`./install.sh --yes --code ~/Models/a.gguf --chat ~/Models/b.gguf` — без запитань.
Windows (PowerShell): `.\install.ps1` (ті самі параметри: `-Yes -Code ... -Chat ...`).

## Вибір моделей

Solomon запускає моделі GGUF і файли `.solomon`, які з них робить `solomon optimize` (менші й
швидші на вашому комп'ютері). Налаштування не радить конкретну модель. Воно лише читає й
показує, що знайшло в `~/Models`, кеші Hugging Face, LM Studio, Ollama і застосунку Solomon:
розмір кожного файлу й чи вміщується він у пам'ять («fits», «tight», «too big»), плюс
нейтральна підказка на кшталт «файли до ~10 ГБ вміщуються з запасом». Обираєте ви:

- **модель для коду** — для MCP-сервера та провайдера для програмування (Codex/OpenCode);
- **модель для чату** — для Claude Desktop і чат-провайдера. Це може бути той самий файл.

Вибір зберігається в `~/.solomon/config` (`code_model=`, `chat_model=`). Змінити пізніше:
`solomon-switch code ШЛЯХ` або `solomon-switch chat ШЛЯХ` (перереєструє всі інструменти), або
попросіть асистента. У самому CLI Solomon команди `solomon config` немає (станом на 0.3.x).

Потрібна модель, якої немає? Попросіть асистента пошукати на Hugging Face. Він покаже файли
GGUF з розмірами, завантажить лише той, який ви підтвердите, і звірить SHA-256, опублікований
Hugging Face.

## Що ви побачите в кожному інструменті

| Інструмент | Що реєструється | Що ви бачите |
|---|---|---|
| **Claude Code** | `claude mcp add --scope user solomon -- ~/.local/bin/solomon mcp --engine auto --file <модель для коду>`; субагент `~/.claude/agents/solomon-coder.md` | Інструменти `mcp__solomon__ask`, `chat`, `summarize`, `complete` (з плагіном — `mcp__plugin_solomon_solomon__*`), агент `solomon-coder`, скіл `solomon-local`. **Вибір моделі в Claude Code (`/model`) не вміє показувати сторонні моделі**, тому Solomon там не з'явиться; Claude доручає йому роботу через інструменти й агента. |
| **Codex** | `[mcp_servers.solomon]` у `~/.codex/config.toml` (позначений блок), примітка про делегування в `~/.codex/AGENTS.md`; провайдер моделі й профілі `solomon` / `solomon-chat`, коли це можливо (див. нижче) | MCP-інструменти Solomon. З провайдером: `solomon-serve code`, потім `codex --profile solomon` — і сам Codex працює на локальній моделі. |
| **OpenCode** | `providers.solomon` (+ `providers.solomon-chat`, якщо для чату інший файл) і `mcp.servers.solomon` у `~/.config/opencode/opencode.json` | Моделі Solomon у `/models` (спершу запустіть `solomon-serve code` / `solomon-serve chat`) і MCP-інструменти. |
| **Cursor** | `mcpServers.solomon` у `~/.cursor/mcp.json` | Інструменти Solomon у списку MCP. |
| **Claude Desktop** | `mcpServers.solomon` у `claude_desktop_config.json` (модель для чату) | Solomon у Connectors. |
| **Continue / Cline** | нічого не змінюється; налаштування виводяться на екран | OpenAI-сумісний провайдер `http://127.0.0.1:8080/v1`. |

`--engine auto` змушує кожен MCP-сервер використовувати спільний рушій застосунку Solomon, поки
застосунок запущений (адреса й ключ з `~/Library/Application Support/Solomon/engine.json`), тож
кілька інструментів не завантажують кожен свою копію моделі. Без застосунку модель
завантажується під час першого виклику.

**Чесно про Codex і провайдер моделі:** нинішній Codex спілкується з власними провайдерами
лише через Responses API (`wire_api = "responses"`). Solomon CLI 0.3.x віддає
`/v1/chat/completions`, а не `/v1/responses`. Тому налаштування перевіряє `solomon serve --help`
і додає провайдер, лише коли там є `/v1/responses`; доти Solomon доступний у Codex як
MCP-інструменти. Після оновлення Solomon з цим ендпоінтом «онови Solomon» додасть провайдер
автоматично (`--force-codex-provider` записує його примусово).

## Оновлення

- **Плагін Claude Code:** на старті сесії, не частіше ніж раз на день, хук перевіряє останній
  реліз (таймаут 8 с, мовчить без мережі). Якщо він новіший — завантажує, звіряє `SHA256SUMS`,
  одним кроком замінює `~/.local/bin/solomon` і показує один рядок, наприклад «Solomon CLI
  updated 0.3.0 -> 0.3.1 (checksum verified)». Запущений MCP-сервер лишається старим процесом;
  наступна сесія використовує нову версію.
- **Попросіть асистента** «онови Solomon» або запустіть `solomon-update`. Обидва
  перереєструють інструменти, які налаштовували раніше.
- **У фоні:** `solomon-setup.sh auto-update on` додає щоденне завдання launchd (macOS) або
  таймер systemd користувача (Linux); `install.ps1 -EnableAutoUpdate` — завдання Task Scheduler
  (Windows). Типово вимкнено; `auto-update off` / `-DisableAutoUpdate` прибирає.
- `auto_update=0` у `~/.solomon/config` (або `SOLOMON_AUTO_UPDATE=0`) вимикає автоматичні
  перевірки. Оновлення ніколи не понижує новішу локальну збірку.

## Безпека

- CLI завантажується лише з релізів `github.com/Roholevs/solomon-cli` через HTTPS. Архів
  звіряється з `SHA256SUMS` того ж релізу; розбіжність або відсутній запис зупиняє
  встановлення, поточний файл лишається на місці.
- Новий файл копіюється поруч зі старим, пробно запускається (`--version`) і лише тоді
  переміщується на його місце.
- Завантаження моделей приймає тільки адреси `https://huggingface.co/` і звіряє SHA-256 від
  Hugging Face.
- Теки моделей (Ollama, LM Studio, кеш Hugging Face) лише читаються.
- Кожен файл конфігурації копіюється в `~/.solomon/backups/<час>/` перед зміною. Наявні записи,
  створені не цим інструментом, не чіпаються без `--replace`.
- Жодної телеметрії, аналітики чи інших мережевих запитів.

## Видалення

```bash
./install.sh --uninstall          # або попросіть: «видали Solomon»
./install.sh --uninstall --purge  # ще й видалити ~/.local/bin/solomon і налаштування ~/.solomon
```

Видаляються всі зроблені реєстрації. Файл конфігурації, який не змінювався після налаштування,
відновлюється з резервної копії байт-у-байт; у файлі, який ви потім редагували, зберігаються
ваші зміни, а зникають лише записи Solomon. Резервні копії лишаються в `~/.solomon/backups`.
Windows: `.\install.ps1 -Uninstall [-Purge]`. Плагін: `/plugin uninstall solomon@solomon-integrations`.

## Довідка по скрипту

`skills/solomon-setup/scripts/solomon-setup.sh help`:

| Команда | Що робить |
|---|---|
| `status [--offline]` | встановлена й остання версії, знайдені інструменти, вибрані моделі |
| `install-cli` | встановити останній реліз (нічого не робить, якщо версія актуальна) |
| `update [--if-due] [--hook]` | оновити, якщо є новіший реліз, і перереєструвати |
| `models` | локальні моделі з розміром і оцінкою пам'яті |
| `search-hf --query X`, `hf-files --repo O/N` | пошук файлів GGUF на Hugging Face |
| `download-model --repo O/N --filename F` | завантаження після підтвердження, з перевіркою SHA-256 |
| `use-model --code X --chat Y [--reregister]` | вибір моделей (шлях або номер зі списку `models`) |
| `register --hosts СПИСОК` | `claude-code,codex,opencode,cursor,claude-desktop`, `detected` або `all` |
| `install-skill --hosts claude-code,codex` | скопіювати скіли в `~/.claude/skills` / `~/.agents/skills` |
| `verify [--call]` | MCP-рукостискання (модель не завантажується); `--call` — один запит до моделі |
| `auto-update on\|off` | щоденна фонова перевірка |
| `uninstall [--purge]` | прибрати реєстрації, відновити резервні копії |

Допоміжні команди в `~/.local/bin`: `solomon-update`, `solomon-serve [code|chat]`
(OpenAI-сумісний сервер на порту 8080 / 8081 з вибраною моделлю), `solomon-switch`.

## Тести

`tests/run-tests.sh` працює в тимчасовому HOME з фейковими конфігураціями Claude Code / Codex /
OpenCode / Cursor / Claude Desktop: завантажує справжній останній реліз (близько 0,5 МБ),
перевіряє кожну записану конфігурацію (TOML і JSON розбираються, наявні записи збережені,
повторний запуск дає ідентичні байти), MCP-рукостискання, зміну моделей, оновлення (старіша
версія, новіша локальна збірка, підмінений архів, відсутня контрольна сума), хук плагіна,
файли автооновлення та видалення (відновлення байт-у-байт). Модель ніколи не завантажується.
`REAL_CLAUDE=1` додатково встановлює плагін справжнім `claude` у тимчасовий HOME.

## Використана документація

Див. розділ «Documentation used» в [README.md](README.md#documentation-used).

## Ліцензія

MIT для скриптів і файлів цього репозиторію. Solomon CLI має власну ліцензію (див. репозиторій
[solomon-cli](https://github.com/Roholevs/solomon-cli)).
