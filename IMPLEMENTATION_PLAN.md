# MultiDock — План реализации

## Обзор

Нативное macOS 26 (Tahoe) приложение на Swift/AppKit — панель быстрого запуска, отображающаяся на всех мониторах, с перемещением окон между экранами и превью окон.

---

## Фаза 0 — Инициализация проекта

### 0.1. Создание Xcode-проекта
- Создать Swift Package / Xcode project с таргетом macOS 26.0+
- Настроить `Info.plist`:
  - `LSUIElement = true` (приложение без иконки в Dock, только menu bar)
  - Описание для Accessibility и Screen Recording permissions
- Создать структуру директорий по ТЗ (Models, Views, Controllers, Settings, Resources)
- Настроить `Assets.xcassets` (иконка приложения)
- Настроить entitlements: без sandbox (`com.apple.security.app-sandbox = false`)

### 0.2. Точка входа
- `MultiDockApp.swift` — `@main` с `NSApplicationDelegateAdaptor`
- `AppDelegate.swift` — базовый жизненный цикл: `applicationDidFinishLaunching`, `applicationWillTerminate`
- Menu bar status item (NSStatusItem) как точка доступа к настройкам и выходу

---

## Фаза 1 — MVP: одна панель с иконками (Этап 1 ТЗ)

### 1.1. Модели данных
**Файлы:** `Models/DockItem.swift`, `Models/DockConfiguration.swift`

- `DockItem`: `bundleId`, `path`, `order`, computed `icon` (через `NSWorkspace.shared.icon(forFile:)`), computed `displayName`
- `DockConfiguration`: `items: [DockItem]`, `iconSize: CGFloat`, `version: Int`
  - Загрузка/сохранение из `~/Library/Application Support/MultiDock/config.json`
  - Начальный хардкод: Safari, Finder, System Settings, Terminal, Notes

### 1.2. Панель дока
**Файлы:** `Views/DockPanelWindow.swift`, `Views/DockPanelView.swift`, `Views/DockItemView.swift`

**DockPanelWindow (NSPanel):**
- `styleMask: [.borderless, .nonactivatingPanel]`
- `level: .floating`
- `collectionBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary]`
- `isFloatingPanel = true`, `hidesOnDeactivate = false`
- `hasShadow = true`, `isOpaque = false`, `backgroundColor = .clear`
- Хранит ссылку на `NSScreen`
- Content view: `NSGlassEffectView` с `cornerRadius = 16`

**DockPanelView (NSView):**
- Horizontal layout иконок (NSStackView или ручной layout)
- Адаптивная ширина по количеству иконок
- Отступы: 8pt по краям, 4pt между иконками

**DockItemView (NSView):**
- `NSImageView` 48×48 для иконки
- Hover tracking (`NSTrackingArea`) → highlight фона
- Tooltip (через `toolTip` property)
- Индикатор запущенности — маленький кружок (6×6) под иконкой
- Клик → callback (делегат/замыкание)

### 1.3. Отслеживание запущенных приложений
**Файл:** `Controllers/AppLauncher.swift`

- При инициализации: `NSWorkspace.shared.runningApplications` → Set<String> bundleId
- Подписка на `didLaunchApplicationNotification`, `didTerminateApplicationNotification`
- Обновление индикаторов запущенности в DockItemView
- Метод `launch(bundleId:)` через `NSWorkspace.shared.openApplication(at:configuration:)`

### 1.4. Позиционирование панели
- Вычислить frame: `x = screen.visibleFrame.midX - panelWidth/2`, `y = screen.visibleFrame.minY + 8`
- При изменении конфигурации (добавление/удаление иконок) — пересчитать ширину и позицию

**Результат фазы 1:** Одна плавающая панель внизу основного экрана, с иконками 5 приложений, hover-подсветкой, точками запущенности, запуском по клику.

---

## Фаза 2 — Мультимонитор + перемещение окон (Этап 2 ТЗ)

### 2.1. ScreenManager
**Файл:** `Controllers/ScreenManager.swift`

- Словарь `[NSScreen: DockPanelWindow]`
- При инициализации: создать панель для каждого `NSScreen.screens`
- Подписка на `NSApplication.didChangeScreenParametersNotification`:
  - Сравнить текущие экраны с сохранёнными
  - Создать панели для новых экранов
  - Удалить панели для отключённых экранов
  - Пересчитать позиции для изменившихся экранов
- Экраны идентифицировать по `screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]`

### 2.2. Accessibility — проверка разрешений
**Интеграция в AppDelegate:**

- При запуске: `AXIsProcessTrusted()` → если false, показать alert с инструкцией и кнопкой "Открыть настройки"
- Кнопка открывает `System Settings > Privacy & Security > Accessibility`
- Polling каждые 2 секунды пока разрешение не получено (или уведомить пользователя перезапустить)

### 2.3. WindowMover
**Файл:** `Controllers/WindowMover.swift`

- `getWindows(for bundleId:) -> [WindowInfo]`
  - `WindowInfo`: `title`, `windowId (CGWindowID)`, `frame (CGRect)`, `screenIndex`, `isMinimized`, `isFullScreen`
  - Через `AXUIElementCreateApplication(pid)` → `kAXWindowsAttribute`
  - Для каждого AX-окна: получить `kAXPositionAttribute`, `kAXSizeAttribute`, `kAXTitleAttribute`, `kAXMinimizedAttribute`
  - Определить на каком экране находится окно по его frame vs `NSScreen.screens`
- `moveWindow(axWindow:, to screen:)`
  - Вычислить целевую позицию: центр `screen.visibleFrame`
  - Если окно больше экрана — подогнать размер через `kAXSizeAttribute`
  - Установить `kAXPositionAttribute`
  - `NSRunningApplication.activate(options: .activateIgnoringOtherApps)`
- Обработка fullscreen: проверить `kAXFullScreenAttribute` — если true, только активировать

### 2.4. Логика клика по иконке запущенного приложения
**В DockItemView / DockPanelView:**

- Если приложение не запущено → запустить
- Если запущено, 1 окно → `WindowMover.moveWindow()` на текущий экран
- Если запущено, >1 окно → показать picker (фаза 3)
- Определение "текущего экрана" — через `DockPanelWindow.screen`

**Результат фазы 2:** Панели на всех мониторах. Клик по запущенному приложению перемещает его окно на экран, где был клик.

---

## Фаза 3 — Window Picker (Этап 3 ТЗ)

### 3.1. WindowThumbnail
**Файл:** `Controllers/WindowThumbnail.swift`

- `thumbnail(for windowId: CGWindowID, maxSize: NSSize) -> NSImage?`
  - `CGWindowListCreateImage(.null, .optionIncludingWindow, windowId, .bestResolution)`
  - Масштабирование с сохранением пропорций до ~200×125 pt
- `hasScreenRecordingPermission() -> Bool`
  - Попытка захватить скриншот → проверить размер (пустой = нет разрешения)
- Кеширование: `NSCache<NSNumber, NSImage>` на время жизни popup

### 3.2. WindowPickerPanel
**Файл:** `Views/WindowPickerPanel.swift`

- `NSPanel` (borderless, nonactivating), `NSGlassEffectView` фон
- Позиционирование: над кликнутой иконкой (вычислить по frame DockItemView)
- Горизонтальный `NSScrollView` с элементами:
  - `NSImageView` — миниатюра (200×125) или placeholder "Нет превью"
  - `NSTextField` — заголовок окна (truncate, max 1 строка)
  - `NSTextField` — метка монитора ("Монитор 1", "Монитор 2")
- При >5 окнах — горизонтальный скролл
- Закрытие:
  - `NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown)` — клик вне popup
  - Key handler: Escape
  - Повторный клик по той же иконке
- Graceful degradation: если нет Screen Recording — показывать только заголовки окон (без миниатюр, крупнее текст)

### 3.3. Option+клик
- В обработчике клика проверять `NSEvent.modifierFlags.contains(.option)`
- Если option зажат и >1 окно → `WindowMover.moveAllWindows(bundleId:, to: screen)` без popup

**Результат фазы 3:** При клике по приложению с несколькими окнами — popup с превью для выбора. Option+клик перемещает все окна.

---

## Фаза 4 — Системный Dock + управление списком (Этап 4 ТЗ)

### 4.1. SystemDockManager
**Файл:** `Controllers/SystemDockManager.swift`

- `saveDockSettings()`:
  - `Process` + `/usr/bin/defaults read com.apple.dock autohide`
  - `Process` + `/usr/bin/defaults read com.apple.dock autohide-delay`
  - `Process` + `/usr/bin/defaults read com.apple.dock autohide-time-modifier`
  - Сериализовать в `dock-backup.json`
- `hideDock()`:
  - Серия `defaults write` + `killall Dock`
- `restoreDock()`:
  - Прочитать `dock-backup.json`, восстановить значения, `killall Dock`, удалить backup
- `checkOrphanedBackup()`:
  - При запуске: если `dock-backup.json` существует → показать alert "Обнаружены сохранённые настройки Dock. Восстановить?"
- Signal handlers:
  - `signal(SIGTERM, handler)`, `signal(SIGINT, handler)` → вызвать `restoreDock()`
  - `NSSetUncaughtExceptionHandler` для crash-ов

### 4.2. Drag & Drop на панель
**В DockPanelView:**

- `registerForDraggedTypes([.fileURL])`
- `draggingEntered` → проверить что это `.app` (UTI = `com.apple.application-bundle`)
- `performDragOperation` → извлечь путь, создать `DockItem`, добавить в конфигурацию
- Визуальная индикация: показать "место вставки" (полоска между иконками)

### 4.3. Drag & Drop для переупорядочивания
**В DockItemView / DockPanelView:**

- При long press на иконке — начать drag (NSDragging source)
- Drag session: иконка следует за курсором
- Drop на другую позицию → изменить `order` в конфигурации
- Drag за пределы панели (>50pt) → анимация "poof" + удаление (как в системном Dock)

### 4.4. Контекстное меню
**В DockItemView:**

- `menu(for:)` → `NSMenu` с пунктами:
  - "Убрать из дока" → удалить из конфигурации
  - "Показать в Finder" → `NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")`
  - Separator
  - "Настройки MultiDock…" → открыть окно настроек

### 4.5. Персистентность конфигурации
- Сохранение `config.json` при каждом изменении (добавление, удаление, переупорядочивание)
- Дебаунсинг: сохранять не чаще раза в секунду при drag-переупорядочивании

**Результат фазы 4:** Системный Dock скрывается при запуске. Drag & drop для добавления/удаления/перестановки. Контекстное меню. Безопасное восстановление при крашах.

---

## Фаза 5 — Полировка и настройки (Этап 5 ТЗ)

### 5.1. Окно настроек
**Файл:** `Settings/SettingsWindowController.swift`

- Простое окно (NSWindow) или NSTabView:
  - **Общие:** размер иконок (сегментированный контрол: 36/48/64), автозапуск (checkbox через `SMAppService`)
  - **Приложения:** таблица (NSTableView) со списком, кнопки +/- для добавления/удаления
  - **Dock:** кнопка "Показать системный Dock" / "Скрыть системный Dock"
- Открывается из: menu bar status item, контекстное меню "Настройки MultiDock…"

### 5.2. Перемещение окна нового приложения
**В AppLauncher:**

- После `openApplication()` запомнить экран, с которого был клик
- Подписаться на `didLaunchApplicationNotification` + polling (каждые 200ms, таймаут 5 сек)
- Когда окно появилось → `WindowMover.moveWindow()` на запомненный экран
- Не перемещать если пользователь уже переключился на другое

### 5.3. Edge cases
- **Fullscreen окна:** детект через `kAXFullScreenAttribute`, только активировать, не перемещать
- **Минимизированные окна:** `kAXMinimizedAttribute` → снять минимизацию (`kAXMinimizedAttribute = false`) перед перемещением
- **Приложения без окон:** (фоновые, menu bar apps) — показать только индикатор запущенности, при клике только активировать
- **Переподключение мониторов:** ScreenManager пересчитывает и воссоздаёт панели
- **Изменение разрешения/масштаба:** пересчёт позиций панелей

### 5.4. Menu bar status item
- Иконка в menu bar (шаблонная, 18×18)
- Меню: "Настройки…", "Показать системный Dock", separator, "Выход"

**Результат фазы 5:** Полноценное приложение с настройками, автозапуском, обработкой всех edge cases.

---

## Порядок реализации файлов

| # | Файл | Фаза | Зависимости |
|---|------|-------|-------------|
| 1 | `MultiDockApp.swift` | 0 | — |
| 2 | `AppDelegate.swift` | 0 | — |
| 3 | `Models/DockItem.swift` | 1 | — |
| 4 | `Models/DockConfiguration.swift` | 1 | DockItem |
| 5 | `Views/DockItemView.swift` | 1 | DockItem |
| 6 | `Views/DockPanelView.swift` | 1 | DockItemView |
| 7 | `Views/DockPanelWindow.swift` | 1 | DockPanelView |
| 8 | `Controllers/AppLauncher.swift` | 1 | DockConfiguration |
| 9 | `Controllers/ScreenManager.swift` | 2 | DockPanelWindow |
| 10 | `Controllers/WindowMover.swift` | 2 | — |
| 11 | `Controllers/WindowThumbnail.swift` | 3 | — |
| 12 | `Views/WindowPickerPanel.swift` | 3 | WindowThumbnail, WindowMover |
| 13 | `Controllers/SystemDockManager.swift` | 4 | — |
| 14 | `Settings/SettingsWindowController.swift` | 5 | DockConfiguration |

---

## Технические решения

- **Язык:** Swift 6, strict concurrency
- **UI фреймворк:** AppKit (не SwiftUI — нужен низкоуровневый контроль NSPanel, NSGlassEffectView)
- **Минимальная ОС:** macOS 26.0
- **Архитектура:** Delegate pattern + NotificationCenter для коммуникации между компонентами
- **Хранение:** JSON файлы через Codable
- **Без сторонних зависимостей** — всё на системных фреймворках
