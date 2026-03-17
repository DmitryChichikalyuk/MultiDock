# MultiDock — Архитектура

## Обзор

MultiDock — macOS 26 приложение на Swift/AppKit, реализующее плавающую Dock-панель на всех мониторах с перемещением окон между экранами. Приложение работает как LSUIElement (без иконки в системном Dock), управляется через menu bar status item.

---

## Диаграмма компонентов

```
┌─────────────────────────────────────────────────────────────────┐
│                        AppDelegate                              │
│  Инициализация, жизненный цикл, status item, signal handlers   │
└──────┬──────────┬──────────┬───────────┬──────────┬─────────────┘
       │          │          │           │          │
       ▼          ▼          ▼           ▼          ▼
┌──────────┐ ┌────────┐ ┌──────────┐ ┌────────┐ ┌───────────────┐
│  Screen  │ │  App   │ │ System   │ │ Window │ │   Settings    │
│  Manager │ │Launcher│ │  Dock    │ │ Guard  │ │   Window      │
│          │ │        │ │ Manager  │ │        │ │  Controller   │
└────┬─────┘ └───┬────┘ └──────────┘ └────────┘ └───────────────┘
     │           │                                      │
     ▼           │                                      │
┌──────────────┐ │          ┌──────────────────┐        │
│ DockPanel    │ │    ┌────►│ DockConfiguration│◄───────┘
│ Window[]     │ │    │     └────────┬─────────┘
│  (per screen)│ │    │              │
└────┬─────────┘ │    │              ▼
     │           │    │     ┌──────────────┐
     ▼           │    │     │  DockItem[]  │
┌──────────────┐ │    │     └──────────────┘
│ DockPanelView│─┘    │
│  (icons)     │──────┘
└────┬─────────┘
     │
     ▼
┌──────────────┐      ┌──────────────┐      ┌────────────────┐
│ DockItemView │─────►│ WindowMover  │◄─────│WindowThumbnail │
│  (per app)   │      │  (AX API)    │      │(ScreenCaptureKit)│
└──────────────┘      └──────────────┘      └────────┬───────┘
                                                     │
                                            ┌────────▼───────┐
                                            │ WindowPicker   │
                                            │ Panel          │
                                            └────────────────┘
```

---

## Слои приложения

### 1. Точка входа (Entry)

**MultiDockApp.swift** — `@main`, создаёт `NSApplication` и назначает `AppDelegate`.

**AppDelegate.swift** — оркестратор всего приложения:
- Проверяет Accessibility permission (`AXIsProcessTrusted()`)
- Инициализирует компоненты в порядке: DockConfiguration → AppLauncher → ScreenManager → SystemDockManager → WindowGuard
- Создаёт NSStatusItem для menu bar
- Регистрирует signal handlers (SIGTERM, SIGINT) через C-функцию для восстановления Dock при kill

### 2. Модели данных (Models)

**DockItem** — одно приложение в доке:
- Идентификация: `bundleId` (primary key), `path` (к .app bundle)
- Computed: `displayName` (из bundle), `icon` (через `NSWorkspace`), `isInstalled`
- Factory: `DockItem.from(appURL:)` для создания из URL

**DockConfiguration** — singleton-like хранилище:
- Вложенная `Data` struct с Codable (custom decoder для обратной совместимости)
- Поля: `items`, `iconSize`, `showRunningApps`, `autoShrinkSpacing`, `autoShrinkIcons`
- Debounced save: изменения сохраняются не чаще раза в секунду
- Уведомления: `configurationDidChange` через NotificationCenter при каждом изменении
- Дефолтный набор: Finder, Safari, System Settings, Terminal, Notes

### 3. Представления (Views)

#### DockPanelWindow (NSPanel)
Окно-контейнер для одного монитора.

**Критичные настройки:**
```
styleMask:          [.borderless, .nonactivatingPanel]
level:              .floating
collectionBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary]
```

**Click state machine** — логика клика по иконке запущенного приложения:

```
                    ┌─────────────────────────┐
                    │   Приложение не запущено │──► Запустить + переместить на этот экран
                    └─────────────────────────┘

                    ┌─────────────────────────┐
                    │   Несколько окон         │──► Показать WindowPickerPanel
                    │   (Option+Click)         │──► Переместить ВСЕ окна
                    └─────────────────────────┘

                    ┌─────────────────────────┐
                    │   Одно окно              │
                    └────────────┬────────────┘
                                │
                    ┌───────────▼───────────┐
                    │  Окно минимизировано?  │──да──► Unminimize + переместить
                    └───────────┬───────────┘
                               нет
                    ┌───────────▼───────────┐
                    │  Окно на другом       │──да──► Переместить + активировать
                    │  экране/неактивно?    │
                    └───────────┬───────────┘
                               нет
                    ┌───────────▼───────────┐
                    │  Цикл на этом экране: │
                    │  shown → maximize →   │
                    │  minimize → shown...  │
                    └───────────────────────┘
```

**Фон:** `NSGlassEffectView` (macOS 26 Liquid Glass) с fallback на `NSVisualEffectView`.

#### DockPanelView (NSView)
Горизонтальный layout иконок с адаптивным размещением.

**Auto-shrink алгоритм (binary search):**
1. Попытка разместить с базовыми spacing и iconSize
2. Если не помещается + `autoShrinkSpacing` → binary search по spacing (от base до -2)
3. Если всё ещё не помещается + `autoShrinkIcons` → binary search по iconSize (от base до 28)
4. Опциональный разделитель между закреплёнными и только-запущенными приложениями

**Drag & Drop:**
- Принимает `.fileURL` (`.app` bundles) → добавление в конфигурацию

#### DockItemView (NSView)
Одна иконка приложения.

- `NSImageView` с padding 4px
- Hover: белый overlay 15% alpha через `NSTrackingArea`
- Click highlight: белый overlay 25% alpha
- Running indicator: круг 6x6 сверху
- Delegate: `DockItemViewDelegate` (click, rightClick, drag)

#### WindowPickerPanel (NSPanel)
Popup выбора окна при наличии нескольких окон.

- Горизонтальный `NSScrollView` с миниатюрами 320x200
- Async загрузка thumbnails через `WindowThumbnail.captureAsync()`
- `WindowItemButton` — кастомный NSControl с hover-эффектом
- Закрытие: клик вне панели, Escape, клик по другой иконке
- Glass effect фон с fallback

### 4. Контроллеры (Controllers)

#### ScreenManager
Управление панелями для мультимонитора.

```
NSScreen.screens changed
        │
        ▼
  rebuildPanels()  ←── debounce 0.5s
        │
        ├── close existing panels
        ├── create DockPanelWindow per screen
        └── update running indicators
```

- Идентификация экранов: `CGDirectDisplayID` через `NSDeviceDescriptionKey`
- Наблюдает: `didChangeScreenParametersNotification`, `runningAppsChanged`

#### WindowMover
Перемещение окон через Accessibility API.

**Двухфазное получение окон:**
1. `getWindows()` — быстрый AX-only запрос (title, frame, minimized, fullscreen)
2. `resolveWindowIds()` — async ScreenCaptureKit для CGWindowID (для thumbnails)

**Matching логика (AX window ↔ SCKit window):**
1. Exact title match (skip уже использованные ID)
2. Frame proximity fallback (±10px по каждой координате)
3. Skip: Finder desktop windows (minimized + no title)

**Перемещение:**
- Центрирование на целевом экране
- Ограничение размера по `visibleFrame`
- Конвертация координат AX ↔ NS при каждой операции

**Система координат:**
```
AX API (top-left origin):        NS API (bottom-left origin):
┌──────────────┐                 │
│ (0,0)        │                 │
│              │                 │ (0, totalHeight)
│              │                 ┌──────────────┐
│              │                 │              │
└──────────────┘                 │ (0,0)        │
                                 └──────────────┘
```

#### WindowThumbnail
Захват миниатюр окон через ScreenCaptureKit.

- `NSCache<NSNumber, NSImage>` для кеширования по CGWindowID
- Sync API: `capture()` — блокирует через DispatchSemaphore (timeout 2s)
- Async API: `captureAsync()` — неблокирующий для UI
- Retina: запрос 2x размера
- Graceful degradation: nil при отсутствии Screen Recording permission

#### AppLauncher
Отслеживание и запуск приложений.

- `Set<String>` запущенных `bundleIdentifier`
- Наблюдает: `didLaunchApplicationNotification`, `didTerminateApplicationNotification`
- `launch(item, completion)`: запуск → polling AX API каждые 200ms → callback когда окно появилось (timeout 5s)
- Публикует `.runningAppsChanged` notification

#### WindowGuard
Предотвращение перекрытия окнами зоны дока.

```
App launched → register AXObserver
        │
        ├── kAXWindowResizedNotification
        ├── kAXWindowMovedNotification
        └── kAXWindowCreatedNotification
                │
                ▼
        checkAndAdjust(window)
                │
                ├── skip: tiny (<200px), fullscreen, off-screen
                ├── skip: not "maximized-looking" (<85% screen height AND not near bottom)
                └── adjust: reduce height so bottom edge = dock top edge
```

- Fallback: polling каждые 2 секунды (AXObserver не всегда срабатывает)
- Cleanup: снятие observer при завершении приложения

#### SystemDockManager
Управление системным Dock.

**Жизненный цикл:**
```
Запуск MultiDock:
  1. checkOrphanedBackup() → alert если есть стухший бэкап
  2. saveDockSettings() → dock-backup.json
  3. hideDock() → defaults write + killall Dock

Выход:
  1. restoreDock() → restore from backup + killall Dock + delete backup

Kill (SIGTERM/SIGINT):
  1. Signal handler → restoreDock()
```

**Бэкап:** autohide, autohideDelay, autohideTimeModifier → JSON.

### 5. Настройки (Settings)

**SettingsWindowController** — NSWindow 480x440:
- Icon size: NSSegmentedControl (36/48/64)
- Checkboxes: Launch at Login (`SMAppService`), Show Running Apps, Auto-shrink spacing/icons
- NSTableView: список приложений с drag-reorder
- Кнопки: Add (+), Remove (-), Import System Dock, Show/Hide Dock

### 6. Утилиты

**DebugLog** — файловый логгер:
- Запись в `~/Library/Application Support/MultiDock/debug.log`
- Формат: `[ISO8601 timestamp] message`
- Append mode, создаёт файл если не существует

---

## Потоки данных

### Инициализация

```
MultiDockApp
  └── AppDelegate.applicationDidFinishLaunching()
        ├── AXIsProcessTrusted() check
        ├── DockConfiguration.load()
        ├── AppLauncher() — начинает отслеживание
        ├── ScreenManager(config, launcher) — создаёт панели
        ├── SystemDockManager — checkOrphanedBackup(), saveDockSettings(), hideDock()
        ├── WindowGuard(screenManager) — начинает мониторинг
        ├── setupStatusItem() — menu bar
        └── setupSignalHandlers() — SIGTERM, SIGINT
```

### Клик по иконке

```
DockItemView (click)
  └── DockPanelView (delegate)
        └── DockPanelWindow.panelView(didClickItem:)
              ├── Not running → AppLauncher.launch() → wait for window → WindowMover.moveFirstWindow()
              ├── 1 window → state machine (show/maximize/minimize cycle)
              └── N windows → WindowPickerPanel
                    ├── WindowMover.getWindows() + resolveWindowIds()
                    ├── WindowThumbnail.captureAsync() per window
                    └── User clicks thumbnail → WindowMover.moveWindow()
```

### Изменение конфигурации

```
DockConfiguration.setProperty()
  ├── data.property = value
  ├── scheduleSave() — debounce 1s → save() → write JSON
  └── NotificationCenter.post(.configurationDidChange)
        ├── DockPanelView.rebuildItems() — per panel
        └── DockPanelWindow.updatePosition()
```

### Подключение/отключение монитора

```
NSApplication.didChangeScreenParametersNotification
  └── ScreenManager.handleScreenChange()
        └── debounce 0.5s → rebuildPanels()
              ├── close all existing DockPanelWindow
              ├── create new DockPanelWindow per NSScreen
              └── update running indicators
```

---

## Разрешения

| Разрешение | Обязательно | Использование |
|------------|-------------|---------------|
| **Accessibility** | Да | Перемещение окон (AX API), WindowGuard |
| **Screen Recording** | Нет | Миниатюры окон (ScreenCaptureKit). Graceful degradation: список без превью |

---

## Файловая система

```
~/Library/Application Support/MultiDock/
├── config.json         # Конфигурация (items, iconSize, preferences)
├── dock-backup.json    # Бэкап настроек системного Dock (временный)
└── debug.log           # Лог отладки
```

---

## Паттерны коммуникации

| Паттерн | Где используется |
|---------|-----------------|
| **Delegate** | DockItemView → DockPanelView, DockPanelView → DockPanelWindow |
| **NotificationCenter** | DockConfiguration → Views (configurationDidChange), AppLauncher → ScreenManager (runningAppsChanged), NSApplication → ScreenManager (screenParameters) |
| **AXObserver (C callback)** | WindowGuard ← window events per app |
| **async/await + Task** | WindowThumbnail, WindowMover.resolveWindowIds() |
| **DispatchSemaphore** | WindowThumbnail.capture() (sync wrapper over async) |
| **Timer polling** | WindowGuard (2s fallback), AppLauncher.waitForWindow() (0.2s) |

---

## Ограничения и компромиссы

1. **Координаты AX vs NS** — постоянная конвертация; потенциальный источник багов при работе с multi-monitor setups с разным расположением экранов
2. **ScreenCaptureKit для window ID** — AX API не предоставляет CGWindowID напрямую; matching по title+frame неточный
3. **WindowGuard polling** — AXObserver не гарантирует доставку всех событий; 2-секундный polling как страховка
4. **Signal handlers** — ограничены async-signal-safe функциями; восстановление Dock через `Process` в signal handler технически небезопасно, но работает на практике
5. **Debounced save** — при crash между изменением и сохранением (до 1 сек) последние изменения теряются
