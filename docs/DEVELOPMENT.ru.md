# Postwoman

Нативный macOS-клиент (SwiftUI) для запуска Postman-коллекций через Newman. Минимум: macOS 15, Xcode 16+ (проверялось на логике Xcode 26; для Xcode 27 названия настроек могут слегка отличаться).

## Структура проекта

```
Postwoman/
├── project.yml                  # описание проекта для XcodeGen → Postwoman.xcodeproj
├── .gitignore
├── scripts/
│   ├── build-app.sh             # сборка Postwoman.app без Xcode
│   ├── embed-runtime.sh         # кладёт node + newman внутрь .app и подписывает node (вызывается и из Xcode)
│   ├── resign-node.sh           # восстановление подписи node и печати .app в уже собранном .app
│   └── update-runtime.sh        # обновление Vendor/ из npm (нужен только для смены версий)
├── Vendor/                      # зашитый рантайм (в репозитории, сборка работает офлайн)
│   ├── newman-runtime.tgz       # Newman 6.2.3 + зависимости, чистый JavaScript (12 МБ)
│   ├── node-bin-darwin-arm64-22.22.0.tgz   # официальный Node.js 22.22.0 для arm64, неизменённый npm-пакет (44 МБ)
│   └── SHA512SUMS               # контрольные суммы, проверяются при каждой сборке
├── Resources/
│   ├── Info.plist               # свойства приложения
│   ├── Postwoman.entitlements   # App Sandbox ВКЛЮЧЁН (сеть, выбранные пользователем папки, закладки)
│   ├── Node.entitlements        # подпись встроенного node (sandbox inherit + JIT)
│   ├── runner.js                # обёртка Newman (кладётся в Contents/Resources)
│   └── Assets.xcassets/AppIcon.appiconset
└── Sources/
    ├── App/      PostwomanApp.swift (@main, AppDelegate), AppCommands.swift (горячие клавиши)
    ├── Model/    JSON.swift, Node.swift, JSONFormat.swift (Beautify, комментарии //)
    ├── Store/    Store.swift, LogStore.swift, HistoryStore.swift (история запросов)
    ├── Runner/   Runner.swift, ExecResult.swift, EmbeddedRuntime.swift (запуск встроенного node с таймаутом, Test newman), StorageLocation.swift (папка хранения, security-scoped закладка)
    └── Views/    ContentView, SidebarView, RequestEditor, FolderEditor, BulkEditor, RunnerView,
                  GlobalsView, LogTabView, HistoryTab, PinnedScroll (закрепление логов внизу), SettingsView
```

## Как устроено приложение внутри

```
Postwoman.app/Contents/
├── MacOS/Postwoman
├── Helpers/node                          # Node.js, подписан Node.entitlements
└── Resources/
    ├── runner.js
    └── newman/node_modules/newman/...    # Newman и его зависимости
```
Приложение запускает `Contents/Helpers/node` напрямую, без оболочки и PATH, с минимальным окружением. Ничего не нужно устанавливать, путь к newman задавать не нужно. Settings → Newman показывает состояние и кнопку Test (версии node и newman). Стартует только Apple Silicon (arm64): macOS 27 других Mac не поддерживает.

## Где что хранится (папка хранения из Settings)

Приложение работает в App Sandbox. По умолчанию данные лежат в контейнере: `~/Library/Containers/com.postwoman.app/Data/Library/Application Support/Postwoman`. Любую другую папку выберите в Settings → Choose…: macOS выдаёт доступ к ней, а приложение запоминает его в закладке. Переход со старой, не sandbox-версии: выберите её папку (обычно `~/Documents/Postwoman`).


```
<папка хранения>/
├── collections/*.postman_collection.json   # коллекции; в каждый запрос добавлен служебный ключ _postwoman_id
├── globals.json
└── history/<id запроса>.jsonl              # история: одна строка = один запуск (JSON), новые строки дописываются в конец
```
- Формат коллекций совместим со старыми версиями: добавлен только внутренний ключ `_postwoman_id` у запросов. Старые файлы при первом запуске получают id и сохраняются заново, остальное содержимое не меняется. При экспорте в Postman этот ключ не выгружается.
- История хранится отдельно и не раздувает коллекции. Копия запроса получает новый id и начинает с пустой истории; удаление запроса удаляет его историю.
- Срок хранения истории: Settings → History, по умолчанию 6 месяцев, можно указать любое число месяцев или дней. Очистка при запуске, после прогонов и при закрытии Settings; кнопка «Delete older executions now» запускает её сразу.

## Что убрать из старого проекта

- `Package.swift`, `Package.resolved`, папки `.build/` и `.swiftpm/`: приложение больше не собирается как Swift Package.
- Старые `Sources/Postwoman/Models.swift`, `Store.swift`, `Runner.swift`, `Views.swift`: их содержимое разложено по новым файлам.
- Если создавали проект вручную: шаблонные `ContentView.swift`, `PostwomanApp.swift`, `Assets.xcassets` и `Preview Content` из шаблона Xcode.

## Сборка, способ А: Xcode через XcodeGen

```
brew install xcodegen
cd Postwoman
xcodegen generate
open Postwoman.xcodeproj
```
Выберите схему Postwoman → My Mac. Для стабильной подписи укажите Team в Signing & Capabilities (или `DEVELOPMENT_TEAM` в `project.yml`). Готовое `.app`: Product → Show Build Folder in Finder. **Не используйте Archive / Export / Distribute из Xcode**: при этом вложенный `Contents/Helpers/node` переподписывается правами приложения и теряет `com.apple.security.inherit` и `allow-jit`, после чего запросы мгновенно падают (node: сигнал 5). Для локальной сборки достаточно обычного Build/Run.

Из командной строки:
```
xcodebuild -project Postwoman.xcodeproj -scheme Postwoman -configuration Release \
  -derivedDataPath build CODE_SIGN_IDENTITY=- build
# → build/Build/Products/Release/Postwoman.app
```

## Сборка, способ Б: скрипт без Xcode-проекта

Нужны Xcode или Command Line Tools.
```
bash scripts/build-app.sh               # → build/Postwoman.app (arm64, ad-hoc подпись, node и newman внутри)
bash scripts/build-app.sh --run         # собрать и запустить
bash scripts/build-app.sh --sign "Developer ID Application: Имя (TEAMID)"
```

## Правила сборки и подписи (обязательны при каждой сборке)

1. Собирайте только через `bash scripts/build-app.sh` (при необходимости с `--sign` / идентичностью подписи) либо через `xcodegen` + обычный Build/Run в Xcode. Не используйте Archive / Export / Distribute из Xcode.
2. Запрещены `codesign --deep`, `codesign --force` на всём `.app` с `--deep` и любая переподпись вложенных бинарников правами приложения. Подпись идёт строго по порядку:
   а) `Contents/Helpers/node` подписывается с `Resources/Node.entitlements` (это делает `scripts/embed-runtime.sh`);
   б) затем само приложение подписывается с `Resources/Postwoman.entitlements`, без `--deep`.
3. Не меняйте `Resources/Node.entitlements`, `scripts/embed-runtime.sh` и порядок подписи без явного запроса.
4. После каждой сборки, до упаковки архива, проверьте:
```
codesign -d --entitlements - <App>/Contents/Helpers/node
```
В выводе обязательно должны быть `com.apple.security.inherit` и `com.apple.security.cs.allow-jit`. Если их нет, сборка считается неудачной: выполните `bash scripts/resign-node.sh <App>` и проверьте снова.
```
codesign --verify --strict --verbose=1 <App>
```
Должно быть без ошибок. Архив (zip) для выдачи упаковывается из уже проверенного приложения, без повторной подписи.

## Что не должно попадать в репозиторий

В `.gitignore` исключены `build/`, `DerivedData/`, `*.xcodeproj` и `*.xcworkspace` (проект генерируется из `project.yml` через `xcodegen generate`), сертификаты `*.p12` / `*.cer`, профили `*.provisionprofile` / `*.mobileprovision`, файлы `.env`, а также локальные данные Xcode и редакторов.

## Сборка, способ В: проект в Xcode вручную

1. File → New → Project → macOS → App. Name: Postwoman, Interface: SwiftUI, Language: Swift, Storage: None, Testing: без тестов.
2. Удалите шаблонные `PostwomanApp.swift`, `ContentView.swift` (Move to Trash).
3. Перетащите в проект папку `Sources` (Create groups, target Postwoman отмечен), файл `Resources/runner.js` (target отмечен) и `Resources/Assets.xcassets` (вместо шаблонного).
4. Target → Signing & Capabilities: добавьте **App Sandbox** с галками Outgoing Connections (Client) и User Selected File: Read/Write; Hardened Runtime оставьте. Добавьте build phase Run Script: `/bin/bash "$SRCROOT/scripts/embed-runtime.sh" "$TARGET_BUILD_DIR/$WRAPPER_NAME" "${EXPANDED_CODE_SIGN_IDENTITY:--}"`, повторно подписывать приложение в скрипте не нужно: Xcode подпишет его сам после этой фазы. Build Settings: Architectures = arm64, User Script Sandboxing = No. Проще способ А: все эти настройки уже в `project.yml`.
5. Target → Build Settings:
   - Swift Language Version = **Swift 5**
   - Default Actor Isolation = **nonisolated** (в новых шаблонах стоит MainActor)
   - Approachable Concurrency = No
   - macOS Deployment Target = 15.0
   - Info.plist File = `Resources/Info.plist`, Generate Info.plist File = No
   - Code Signing Entitlements = `Resources/Postwoman.entitlements`

## Секретные переменные

В Globals справа от значения стоит замок. Нажатие скрывает значение: оно хранится зашифрованным, в поле видны точки. Глаз рядом показывает значение обратно, замок на скрытой переменной снова делает её обычной.

**Когда спрашивается Touch ID** (при его отсутствии, неудаче или Apple Watch система предложит пароль или часы):
- при первом запуске, где нужны секреты, и при нажатии на замок: ключ запрашивается один раз после старта приложения;
- при каждом показе значения глазом, снова и снова. Показанное значение само скрывается через 30 секунд после последнего ввода, при выходе из вкладки и при переключении в другое приложение; изменённое значение при этом шифруется заново.

**Как это хранится.** В `globals.json` строка вида `pwenc:1:<id ключа>:<base64>`, переменная помечена `"type": "secret"` (это штатный тип Postman, так что формат файла не меняется и файл остаётся валидным).
- Шифр: AES-256-GCM из CryptoKit. Своего шифра нет, своё только оформление: на каждое значение случайная соль и одноразовый ключ через HKDF-SHA256, длина паролей скрыта выравниванием до 64 байт, префикс формата защищён как данные аутентификации, поэтому его нельзя подменить.
- Главный ключ: случайные 256 бит в связке ключей этого Mac (только это устройство, в iCloud не синхронизируется) и ни в одном файле. Если сборка подписана командой разработчика, ключ защищён политикой доступа Keychain «нужно присутствие пользователя», Touch ID проверяет сама система. В сборке «Sign to Run Locally» такой политики нет (нет entitlement), ключ лежит в связке входа, а Touch ID или пароль требует приложение. Какой вариант активен, видно в Settings → Secret variables.
- Значения передаются в node через stdin, на диск они не пишутся. В Log, History и результатах Runner значение заменяется на `‹secret: имя›`. Видны только ключи и тексты, найденные как есть, в виде процентного кодирования и в виде экранирования внутри JSON. Секреты, лежащие внутри base64 (например Basic-авторизация) и полученные скриптами, не маскируются.
- При экспорте коллекции секретные переменные идут только по имени, без значения.

**Ограничения, которые важно знать.**
- Защита рассчитана на утечку файлов (бэкап, облако, копия папки), а не на вредоносную программу с вашими правами на работающем Mac.
- Если связка ключей сброшена или файлы перенесены на другой Mac, зашифрованные значения не прочитать: приложение скажет об этом, значение нужно ввести заново.
- Переменная, которая в файле лежит открытым текстом, но помечена `secret` (импорт из Postman), шифруется при первой разблокировке; до этого рядом с ней стоит предупреждение.
- Кнопка «Lock now» в Settings → Secret variables заставляет спросить Touch ID при следующем запуске.

## Языки интерфейса

25 языков: English, 简体中文, 繁體中文, हिन्दी, Español, Français, العربية, বাংলা, Português, Русский, اردو, Bahasa Indonesia, Deutsch, 日本語, Türkçe, 한국어, Tiếng Việt, Italiano, ไทย, Polski, Українська (русский текст, как и было задумано), Nederlands, فارسی, Română, Svenska. Язык выбирается автоматически по списку предпочитаемых языков macOS (Системные настройки → Основные → Язык и регион). Если подходящего языка нет, интерфейс остаётся английским. Языки с письмом справа налево (арабский, урду, фарси) зеркалят раскладку сами.

Тексты лежат в `Resources/Localization/<язык>.lproj/Localizable.strings`. Ключ — английская фраза из кода. Не переведённый ключ показывается по-английски. В коде надписи SwiftUI (`Text("Run")`, `Button("Save")`) берутся из этих файлов сами, а строки, собранные в коде, идут через `L("…")` (`Sources/Model/Localization.swift`). Чтобы добавить язык, скопируйте любую папку `.lproj`, переведите значения и добавьте код языка в `CFBundleLocalizations` в `Resources/Info.plist`. Технические термины (Params, Headers, Body, JSON, pm.*) и сообщения Log не переводятся, лог остаётся английским для удобства поиска ошибок.

## Скрипты и Visualize

У запроса есть вкладка **Скрипты** (название зависит от языка) с двумя подвкладками **PreScript** и **PostScript** (точка в названии значит, что скрипт не пустой). Это обычный Postman-JavaScript (`pm.request`, `pm.response`, `pm.globals`, `pm.sendRequest`, `pm.test`, `console.log`…): его выполняет newman, поэтому поведение совпадает с Postman. Скрипты хранятся в коллекции как `event` и экспортируются в Postman без изменений. Скрипты папок и коллекции при импорте сохраняются и выполняются, но в приложении не редактируются. Поиск в сайдбаре ищет и по тексту скриптов.

`pm.sendRequest` не показывается как отдельный запрос: в Log он идёт строкой категории `sendRequest` (метод, URL, код, время). Ошибки скриптов и `console.log` попадают в Log и в логи Runner.

`pm.visualizer.set(template, data)`: Handlebars-шаблон отрисовывается и показывается во вкладке **Visualize** результата (в результате Runner; в History он не сохраняется; если скрипт его вызвал, вкладка открывается первой). Внутри страницы работает `pm.getData(cb)`, а `document.execCommand('copy')` пишет в буфер обмена macOS. Ссылки открываются в браузере по умолчанию.

## Версия 0.8 (build 080000): что нового

- **Body**: none · form-data (текст и файлы) · x-www-form-urlencoded · raw (Text/JSON/JavaScript/HTML/XML) · binary. Файлы копируются в `<папка хранения>/files` (так их видит песочница), перед запуском ещё раз копируются во временную папку прогона.
- **`</>`** справа от имени запроса открывает слева панель с curl (кнопка Copy, можно выделить и скопировать часть). Переключатель «Substitute variables» подставляет Globals; секретные остаются как `{{имя}}`.
- **Все заголовки видны**: на вкладке Headers под вашими заголовками серым показаны те, что newman добавляет сам (User-Agent, Accept, Cache-Control, Postman-Token, Host, Accept-Encoding, Connection, Content-Type, Content-Length); кнопка Override превращает строку в свою. В результатах и истории показаны заголовки, реально отправленные newman.
- Вкладки по размеру текста: если места мало, полоса прокручивается и не вылезает за панели.
- **Request / Response**: заголовки и тело объединены и показаны отформатированно (JSON с отступами).
- **Подсветка синтаксиса** (JSON, JavaScript, заголовки, curl, `{{переменные}}`) в скриптах, теле запроса, результатах, истории и панели curl; тексты > 250 000 символов показываются без подсветки.
- **История**: выделение как в Finder (клик, ⇧-клик диапазон, ⌘-клик добавить/убрать, ⌘A, ↑/↓), удаление клавишей Delete / ⌘⌫ или через контекстное меню, с подтверждением.
- **Язык** выбирается в Settings (Automatic или один из 25). Применяется после перезапуска; кнопка «Restart now» перезапускает приложение.

## Сайдбар: горячие клавиши и перетаскивание

| Действие | Клавиши |
|---|---|
| Отправить запрос (вкладка Request) | ⌘↩ |
| Запустить выбранное (коллекция / папка / запрос) | ⌘R |
| Новый запрос / новая папка | ⌘N / ⇧⌘N (создаются **сверху** списка папки, список прокручивается к ним) |
| Переименовать / дублировать | ⌘E / ⌘D |
| Копировать / вырезать / вставить элементы | ⌘C / ⌘X / ⌘V (когда фокус в списке; вставка в выбранную папку или после выбранного запроса) |
| Удалить | Delete, ⌘⌫ |
| Навигация | ↑ ↓ (с ⇧ расширяет выделение), ← свернуть / к родителю, → развернуть, ⌘A выделить всё, ↩ открыть |
| Поиск по коллекциям | ⇧⌘F (или ⌘F, если нет открытого результата); галочка «По содержимому» включает поиск по URL, заголовкам, телам и скриптам, без неё ищет только по названию (с учётом другой раскладки) |
| Поиск в тексте результата / истории | ⌘F (поле над Request / Response; ↩ следующее совпадение) |

Элементы можно перетаскивать: на верхнюю/нижнюю часть строки — до/после, на середину папки — внутрь. Коллекции меняются местами только между собой. Клик по запросу или папке открывает вкладку Request. Редактор запроса помнит открытую вкладку (Params / Headers / Body / Scripts) и положение курсора в теле/скрипте после запуска.

## Импорт cURL, Authorization, заголовки

- **Import → cURL command…** (⇧⌘I, или просто ⌘V в списке, если в буфере команда curl): создаёт запрос из команды. Понимает bash (`\`, `'…'`, `"…"`, `$'…'`), Windows cmd (`^`), склеенные ключи (`-sSLk`, `-XPOST`), `--opt=value`, `-H -d --data-raw --data-binary --data-urlencode -F -u -b -A -e -G -I -T --json --url`. Тело определяется само: JSON, urlencoded, form-data (файлы `@путь`), binary.
- **New Request** внизу сайдбара: пустой запрос сверху выбранной папки (если коллекций нет — создаётся «Collection»), курсор в поле URL.
- **Copy as curl** на вкладке Request в истории и в результатах (Host, Content-Length, Connection, Accept-Encoding, Postman-Token не включаются: curl ставит их сам).
- **Authorization из Postman**: Bearer (в т.ч. пустой), Basic, API Key (header или query → параметр), OAuth2 с access token становятся видимым заголовком/параметром. То, что нельзя превратить заранее (Basic с `{{переменными}}`, Digest, Hawk, AWS и т.п.), остаётся как в импорте, newman применяет его при отправке, сверху показана пометка. Если учётных данных нет (пустой токен), рядом красный значок; при запуске такого запроса запуск не выполняется, вкладка Headers подсвечивается красным, кнопка «Run anyway» отправляет всё равно.
- **User-Agent** по умолчанию `Postwoman/<версия>` (вместо `PostmanRuntime/…`). Автозаголовки User-Agent, Accept, Cache-Control, Postman-Token, Accept-Encoding, Connection можно отключить кнопкой «минус» (newman: `protocolProfileBehavior.disabledSystemHeaders`, как в Postman); Host, Content-Type и Content-Length отключить нельзя.
- **cURL-панель** `</>` открывается справа.

## App Sandbox

Песочница включена: приложение больше ничего не запускает снаружи (ни `/bin/zsh`, ни внешний node/newman) и не читает `~/.zshrc`. Права (`Resources/Postwoman.entitlements`): исходящая сеть, файлы и папки, выбранные в диалогах, закладки на папку хранения. Встроенный `node` подписан с `com.apple.security.inherit`, то есть работает в той же песочнице, плюс `allow-jit` и `allow-unsigned-executable-memory`, без которых V8 не запускается под hardened runtime. Если запросы из приложения не идут, а Test показывает OK, смотрите Log: категории `net` и `node`.

Если встроенный node в песочнице не стартует (Test newman показывает ошибку, в Log видно отказ запуска), это аварийный вариант: в `Resources/Postwoman.entitlements` поставьте `com.apple.security.app-sandbox` в `false` (в `project.yml`: `ENABLE_APP_SANDBOX: NO`), пересоберите. Встроенный node при этом остаётся и работает как раньше.

## Разрешения macOS при первом запуске

- Доступ к файлам и папкам выдаётся через диалоги (Choose…, Import, выбор файла данных, Export), отдельных запросов разрешений нет.
- **Local Network**: если запросы идут на адреса вида `192.168.*`, `10.*` или `*.local`, macOS 15+ спросит разрешение для Postwoman. Если запросы в локальную сеть зависают именно из приложения, а из Терминала работают, проверьте System Settings → Privacy & Security → Local Network и включите Postwoman. Ad-hoc подпись меняется при каждой пересборке, поэтому разрешение может спрашиваться заново; стабильная подпись (свой Team) это устраняет.

## Сохранение, отмена, горячие клавиши (v0.8 раунд D)

- **Автосохранение** (Настройки → Сохранение, по умолчанию вкл.): изменения пишутся сами. Запрос, импортированный из curl, не пишется на диск, пока его не сохранят явно (⌘S).
- **Автосохранение выкл.**: ничего не пишется само; сохранять — ⌘S (выделенные; папка/коллекция — всё внутри) или ⌥⌘S (всё). Несохранённые запросы помечены оранжевой точкой в списке.
- **Выход**: для каждого несохранённого элемента (запрос, структура коллекции, Globals) диалог Сохранить / Отменить изменения / Сохранить все / Отменить все.
- **⌘Z / ⇧⌘Z**: отмена и повтор изменений во всех разделах (снимки через 0,5 с после правки). В поле, где печатаешь, сначала работает обычная отмена текста. История запусков удалённых запросов отменой не восстанавливается.
- **Окно → Горячие клавиши** (и кнопка в Настройках): список всех сочетаний.
- **Переменные** `{{name}}` в URL, заголовках, параметрах и телах подсвечены: оранжевые — известны (Globals или задаются скриптом, `{{$dynamic}}`), красные — нигде не найдены.
- Файл данных раннера (CSV/JSON) и число итераций сбрасываются после успешного запуска; запуск одиночного запроса с вкладки «Запрос» никогда не использует файл данных.

## Раздача на другие Mac

- Скопированное `.app` с ad-hoc подписью на другом Mac блокируется Gatekeeper: `xattr -dr com.apple.quarantine Postwoman.app` или правый клик → Открыть.
- Для нормальной раздачи: подпись Developer ID и нотаризация:
```
bash scripts/build-app.sh --sign "Developer ID Application: Имя (TEAMID)"
ditto -c -k --keepParent build/Postwoman.app Postwoman.zip
xcrun notarytool submit Postwoman.zip --keychain-profile "<профиль>" --wait
xcrun stapler staple build/Postwoman.app
```

## Что нужно на машине, где запускается приложение

Ничего: node и newman зашиты внутрь. Версии меняются так: `NEWMAN_VERSION=… NODE_VERSION=… bash scripts/update-runtime.sh` (нужен npm), затем пересборка.

### Если после Archive/Export запросы мгновенно падают (node: сигнал 5)
Xcode при Archive/Export заново подписывает вложенные бинарники правами приложения, и `Contents/Helpers/node` теряет `com.apple.security.inherit` и `allow-jit`. Проверка: `codesign -d --entitlements - …/Helpers/node` должен показывать `inherit` и `allow-jit`. Исправление: `bash scripts/resign-node.sh /путь/к/Postwoman.app` (идентичность берётся из текущей подписи). После этого нотаризацию нужно повторить. Запускать `node` вручную из Терминала бессмысленно: с `inherit` он работает только как дочерний процесс приложения (Settings → Newman → Test).
