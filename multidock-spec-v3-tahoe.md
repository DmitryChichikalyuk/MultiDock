# MultiDock — Техническое задание (v3 — macOS 26 Tahoe)

## 1. Общее описание

**MultiDock** — нативное macOS-приложение (Swift / AppKit), реализующее панель быстрого запуска приложений (dock), которая:

- Отображается **одновременно на всех подключённых мониторах**
- Позволяет **запускать приложения** из настраиваемого списка избранного
- При клике на уже запущенное приложение **перемещает его окно на тот монитор**, где был произведён клик
- При наличии нескольких окон — **показывает превью для выбора** (по аналогии с Windows taskbar)
- При запуске **скрывает системный Dock**, при выходе — **восстанавливает** его настройки
- Работает как **персональный инструмент** (без sandbox, без подписи для App Store)

---

## 1.1. Контекст: что изменилось в macOS 26 Tahoe

macOS 26 Tahoe (сентябрь 2025) принёс значительные изменения, которые напрямую влияют на MultiDock:

- **Liquid Glass** — новая дизайн-система: Dock, menu bar, сайдбары, тулбары получили полупрозрачный стеклянный материал с преломлением и отражением. Новые API: `NSGlassEffectView`, `NSGlassEffectContainerView`. Заменяет `NSVisualEffectView` для нового стиля
- **Launchpad удалён** — заменён на «Apps» (окно внутри Spotlight). Пользователи массово ищут замену, что валидирует use case MultiDock
- **Нумерация изменилась** — Apple перешла на годовую нумерацию: после macOS 15 (Sequoia) сразу macOS 26 (Tahoe)
- **Последняя версия с Intel** — macOS 26 финально поддерживает Intel-Mac; macOS 27 будет только Apple Silicon
- **Ужесточение Screen Recording** — `.app` бандлы по-прежнему получают промпт, но CLI-утилиты и фоновые сервисы — нет
- **Dock в Liquid Glass** — системный Dock теперь использует Liquid Glass с прозрачностью, кастомными цветами иконок (Light / Dark / Tinted / Clear). MultiDock должен визуально соответствовать

---

## 2. Функциональные требования

### 2.1. Отображение панели

| Параметр | Значение |
|----------|----------|
| Позиция | Внизу экрана, по центру |
| Видимость | Всегда видима на **каждом** подключённом мониторе |
| Уровень окна | Поверх всех окон (`NSWindow.Level.floating`) |
| Поведение при Spaces | Видима на всех рабочих столах (`collectionBehavior: .canJoinAllSpaces`) |
| Реакция на мониторы | Автоматическое создание/удаление панелей при подключении/отключении мониторов |

**Внешний вид:**

- **Liquid Glass** материал через `NSGlassEffectView` (новый API macOS 26) — визуально соответствует системному Dock в Tahoe
- Fallback: `NSVisualEffectView` (если потребуется совместимость с более ранними macOS)
- Светлая/тёмная тема: **автоматически следует за системной настройкой** macOS (включая режимы Light / Dark / Tinted / Clear)
- Скруглённые углы через `NSGlassEffectView.cornerRadius` (~16)
- Иконки приложений с Liquid Glass layering (многослойные иконки, как в системном Dock Tahoe)
- Размер иконок ~48×48 pt с отступами
- Индикатор запущенного приложения (точка под иконкой)
- Адаптивная ширина: панель растёт/сжимается по количеству иконок
- **Hover:** только highlight (подсветка фона иконки), без анимации увеличения
- **Tooltip:** при наведении показывается название приложения

> **Примечание по дизайну:** macOS 26 Tahoe ввёл дизайн-систему Liquid Glass. Системный Dock использует полупрозрачный стеклянный материал с преломлением и отражением контента. MultiDock должен визуально вписываться в эту эстетику. При группировке нескольких стеклянных элементов рядом — использовать `NSGlassEffectContainerView` для корректного визуального поведения.

### 2.2. Управление списком приложений

- Настраиваемый список избранных приложений (JSON-файл в `~/Library/Application Support/MultiDock/`)
- Добавление: drag & drop `.app` на панель или через меню настроек
- Удаление: правый клик → «Убрать из дока» или drag за пределы панели
- Переупорядочивание: drag & drop иконок внутри панели
- Список **единый** для всех мониторов (все панели показывают одинаковый набор)

### 2.3. Запуск приложений

- Клик по иконке **незапущенного** приложения → `NSWorkspace.shared.openApplication(at:configuration:)`
- После запуска — дождаться появления окна и переместить его на монитор, где был произведён клик (через Accessibility API с таймером ожидания)

### 2.4. Перемещение окон запущенных приложений

**Ключевая функция.** При клике по иконке **уже запущенного** приложения:

1. Определить монитор, на котором находится панель, принявшая клик
2. Через Accessibility API (`AXUIElement`) получить список окон целевого приложения
3. Действие зависит от количества окон:

**Одно окно:**
- Переместить окно на монитор, где был произведён клик
- Установить `AXPosition` = координаты целевого монитора (с учётом `NSScreen.frame`)
- Подогнать размер окна, если оно не помещается
- Активировать приложение (`NSRunningApplication.activate`)

**Несколько окон — popup выбора (стиль Windows taskbar):**
- Показать popup-панель над иконкой со списком окон приложения
- Каждый элемент содержит:
  - Миниатюру окна (через `CGWindowListCreateImage` для конкретного windowID)
  - Заголовок окна (`kAXTitleAttribute`)
  - Метку монитора, на котором окно сейчас находится
- Клик по конкретному окну → переместить именно его на текущий монитор
- **Option + клик по иконке** → переместить **все** окна приложения без popup
- Popup закрывается при клике вне его или при Escape

**Реализация popup:**
- `NSPanel` (borderless, nonactivating) позиционируется над иконкой
- Размер миниатюры: ~200×125 pt (пропорционально экрану)
- Горизонтальная раскладка миниатюр (как в Windows)
- При большом количестве окон (>5) — горизонтальный скролл

### 2.5. Управление системным Dock

**При запуске MultiDock:**

1. Сохранить текущие настройки системного Dock:
   - `defaults read com.apple.dock autohide` → запомнить значение
   - `defaults read com.apple.dock autohide-delay` → запомнить значение
   - Хранить в `~/Library/Application Support/MultiDock/dock-backup.json`
2. Скрыть системный Dock:
   ```
   defaults write com.apple.dock autohide -bool true
   defaults write com.apple.dock autohide-delay -float 1000
   defaults write com.apple.dock autohide-time-modifier -float 0
   killall Dock
   ```
   (autohide-delay = 1000 делает Dock фактически невидимым — он не появляется при наведении)

**При выходе из MultiDock (нормальном или аварийном):**

1. Прочитать сохранённые настройки из `dock-backup.json`
2. Восстановить:
   ```
   defaults write com.apple.dock autohide -bool <saved_value>
   defaults write com.apple.dock autohide-delay -float <saved_value>
   defaults delete com.apple.dock autohide-time-modifier  // или восстановить
   killall Dock
   ```
3. Удалить `dock-backup.json`

**Защита от аварийного завершения:**
- Регистрировать signal handlers для SIGTERM, SIGINT
- При crash — при следующем запуске проверить наличие `dock-backup.json` и предложить восстановить настройки Dock

### 2.6. Контекстное меню (правый клик по иконке)

- «Убрать из дока»
- «Показать в Finder»
- Разделитель
- «Настройки MultiDock…»

### 2.7. Настройки

Минимальный набор (окно настроек или menu bar item):

- Размер иконок (36 / 48 / 64 pt)
- Автозапуск при логине (Launch at Login через `SMAppService`)
- Список приложений (добавить / удалить / переупорядочить)

---

## 3. Архитектура

### 3.1. Структура проекта

```
MultiDock/
├── MultiDockApp.swift              # @main, точка входа
├── AppDelegate.swift               # Жизненный цикл, управление системным Dock
├── Models/
│   ├── DockItem.swift              # Модель элемента дока
│   └── DockConfiguration.swift     # Список избранных, размер иконок, настройки
├── Views/
│   ├── DockPanelWindow.swift       # NSPanel для одного монитора
│   ├── DockPanelView.swift         # NSView с иконками
│   ├── DockItemView.swift          # Отдельная иконка с состоянием
│   └── WindowPickerPanel.swift     # Popup выбора окна (превью)
├── Controllers/
│   ├── ScreenManager.swift         # Отслеживание мониторов, создание/удаление панелей
│   ├── WindowMover.swift           # Accessibility API: перемещение окон
│   ├── WindowThumbnail.swift       # Генерация миниатюр окон (CGWindowList)
│   ├── AppLauncher.swift           # Запуск приложений, отслеживание запущенных
│   └── SystemDockManager.swift     # Сохранение/скрытие/восстановление системного Dock
├── Settings/
│   └── SettingsWindowController.swift
└── Resources/
    └── Assets.xcassets
```

### 3.2. Ключевые компоненты

#### ScreenManager

- Подписывается на `NSApplication.didChangeScreenParametersNotification`
- Для каждого `NSScreen` создаёт/уничтожает `DockPanelWindow`
- Рассчитывает frame панели для каждого монитора:
  ```
  panel.x = screen.frame.midX - panelWidth / 2
  panel.y = screen.frame.minY + offset
  ```

#### DockPanelWindow

- `NSPanel` с настройками:
  - `level = .floating`
  - `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`
  - `isFloatingPanel = true`
  - `hidesOnDeactivate = false`
  - `styleMask = [.borderless, .nonactivatingPanel]` — **критично**: панель не должна забирать фокус
- Хранит ссылку на свой `NSScreen` для определения «на каком мониторе кликнули»
- Тема оформления: `appearance = nil` (наследует системную, включая Liquid Glass режимы)
- Фон панели: `NSGlassEffectView` с `contentView` содержащим иконки; иконки группируются через `NSGlassEffectContainerView`

#### WindowMover

- Запрашивает Accessibility permission при первом использовании
- Использует `AXUIElementCreateApplication(pid)` → `kAXWindowsAttribute` → `kAXMainAttribute`
- Устанавливает `kAXPositionAttribute` для перемещения
- Учитывает `NSScreen.frame` и `NSScreen.visibleFrame` (menu bar offset)
- Метод `getWindows(for bundleId:) -> [(title: String, windowId: CGWindowID, frame: CGRect, isOnScreen: Bool)]`

#### WindowPickerPanel

- `NSPanel` (borderless, nonactivating) появляется над кликнутой иконкой, фон через `NSGlassEffectView`
- Содержит горизонтальный `NSScrollView` с миниатюрами
- Каждая миниатюра: `NSImageView` (200×125) + `NSTextField` (заголовок) + метка монитора
- Клик по миниатюре → `WindowMover.move(windowId:, to: screen)` → закрыть popup
- Закрытие: клик вне popup, Escape, повторный клик по иконке

#### WindowThumbnail

- Использует `CGWindowListCreateImage(.null, .optionIncludingWindow, windowID, .bestResolution)` для создания миниатюры конкретного окна
- Масштабирует до ~200×125 pt с сохранением пропорций
- Кеширует на время жизни popup (миниатюры не обновляются в реальном времени)

#### AppLauncher

- Отслеживает запущенные приложения через:
  - `NSWorkspace.shared.runningApplications` (начальный список)
  - `NSWorkspace.didLaunchApplicationNotification` / `didTerminateApplicationNotification` (обновления)
- Сопоставляет по `bundleIdentifier`

#### SystemDockManager

- `saveDockSettings()` → читает `defaults` и пишет в `dock-backup.json`
- `hideDock()` → устанавливает autohide + огромный delay + `killall Dock`
- `restoreDock()` → читает `dock-backup.json`, восстанавливает, killall Dock, удаляет backup
- `checkOrphanedBackup()` → вызывается при запуске; если backup файл существует — предлагает восстановить

### 3.3. Хранение данных

```json
// ~/Library/Application Support/MultiDock/config.json
{
  "version": 1,
  "iconSize": 48,
  "items": [
    {
      "bundleId": "com.apple.Safari",
      "path": "/Applications/Safari.app",
      "order": 0
    },
    {
      "bundleId": "com.microsoft.VSCode",
      "path": "/Applications/Visual Studio Code.app",
      "order": 1
    }
  ]
}
```

```json
// ~/Library/Application Support/MultiDock/dock-backup.json
{
  "autohide": false,
  "autohide-delay": 0.5,
  "autohide-time-modifier": null,
  "saved_at": "2026-03-16T12:00:00Z"
}
```

---

## 4. Ограничения и риски

### 4.1. Accessibility API

- **Требует разрешения** пользователя: System Settings → Privacy & Security → Accessibility
- При первом запуске проверить `AXIsProcessTrusted()` и показать инструкцию если нет
- Некоторые приложения (особенно Electron-based) могут некорректно реагировать на `AXPosition`

### 4.2. Перемещение окна нового приложения

- macOS **не даёт контролировать**, на каком мониторе откроется окно нового приложения
- Workaround: после запуска дождаться появления окна (notification + polling с таймаутом 5 сек) и переместить через AX API
- Задержка может составлять 0.5–2 секунды для «тяжёлых» приложений

### 4.3. Полноэкранные приложения

- Окна в macOS fullscreen нельзя переместить через AX API
- Решение: при клике — только активировать, без перемещения

### 4.4. Миниатюры окон и Screen Recording

- `CGWindowListCreateImage` требует Screen Recording permission (начиная с macOS 15, сохраняется в macOS 26)
- **macOS 26 Tahoe ужесточила политику**: command-line tools и background services больше не получают промпт на Screen Recording; разрешение работает только для полноценных `.app` бандлов — MultiDock как .app это условие выполняет
- При отсутствии разрешения — показывать список с заголовками окон без миниатюр (graceful degradation)
- Некоторые окна (например, DRM-контент) могут возвращать пустую миниатюру

### 4.5. Восстановление системного Dock

- Если MultiDock завершится аварийно (kill -9, kernel panic) — `dock-backup.json` останется
- При следующем запуске — обнаружить backup и предложить восстановить
- Если пользователь случайно удалит backup — стандартный Dock останется скрытым; в настройках добавить кнопку «Показать системный Dock»

### 4.6. Stage Manager / Mission Control

- При включённом Stage Manager поведение окон может быть непредсказуемым
- На первом этапе — не поддерживается; требуется тестирование

---

## 5. Этапы разработки

### Этап 1 — MVP (~2-3 дня)

- [ ] Проект Xcode, базовая структура
- [ ] Одна `NSPanel` с захардкоженным списком из 5 иконок
- [ ] Отображение на одном мониторе, визуальный стиль (блюр, скругления, тема по системе)
- [ ] Highlight при hover + tooltip
- [ ] Запуск приложений по клику
- [ ] Индикатор запущенности (точка)

### Этап 2 — Мультимонитор + перемещение окон (~2-3 дня)

- [ ] `ScreenManager`: панель на каждом мониторе
- [ ] `WindowMover`: перемещение окна через Accessibility API
- [ ] Определение монитора по клику
- [ ] Проверка и запрос Accessibility permission
- [ ] Перемещение единственного окна по клику

### Этап 3 — Window Picker (~2-3 дня)

- [ ] `WindowPickerPanel`: popup с миниатюрами окон
- [ ] `WindowThumbnail`: генерация превью через CGWindowList
- [ ] Логика: 1 окно → сразу перемещать, >1 окно → показать picker
- [ ] Option+клик → переместить все окна
- [ ] Graceful degradation без Screen Recording permission

### Этап 4 — Системный Dock + управление списком (~2-3 дня)

- [ ] `SystemDockManager`: сохранить / скрыть / восстановить
- [ ] Защита от аварийного завершения (backup файл, signal handlers)
- [ ] Drag & drop `.app` файлов на панель
- [ ] Drag & drop для переупорядочивания
- [ ] Контекстное меню (удалить, показать в Finder)
- [ ] Персистентность (config.json)

### Этап 5 — Полировка (~1-2 дня)

- [ ] Окно настроек (размер иконок, автозапуск, список приложений)
- [ ] Обработка подключения/отключения мониторов
- [ ] Перемещение окна при запуске нового приложения
- [ ] Обработка edge-cases (fullscreen, minimized, приложения без окон)
- [ ] Кнопка «Показать/скрыть системный Dock» в настройках

---

## 6. Требования к системе

- **macOS 26.0+ (Tahoe)** — для `NSGlassEffectView` (Liquid Glass), актуальных Accessibility API, `SMAppService`
- **Xcode 26+** (для SDK macOS 26 и Liquid Glass API)
- Mac с Apple Silicon (рекомендуется) или поддерживаемый Intel Mac (macOS 26 — последняя версия с поддержкой Intel)
- Разрешения:
  - **Accessibility** (обязательно) — для перемещения окон
  - **Screen Recording** (опционально) — для миниатюр окон в Window Picker
