# MultiDock — CLAUDE.md

## Проект

MultiDock — нативное macOS 26 (Tahoe) приложение. Dock-панель быстрого запуска, отображающаяся на всех мониторах одновременно. Перемещает окна приложений между экранами по клику. Скрывает системный Dock.

## Статус

Все фазы реализации (0–5) завершены. Приложение feature-complete и production-ready.

## Стек

- **Язык:** Swift 6, strict concurrency
- **UI:** AppKit (NSPanel, NSGlassEffectView, NSView). НЕ SwiftUI — нужен низкоуровневый контроль над NSPanel и Liquid Glass
- **Минимальная ОС:** macOS 26.0 (Tahoe)
- **Xcode:** 26+
- **Фреймворки:** AppKit, ApplicationServices, CoreGraphics, ServiceManagement, ScreenCaptureKit
- **Зависимости:** никаких сторонних — только системные фреймворки
- **Sandbox:** отключен (`com.apple.security.app-sandbox = false`)
- **LSUIElement:** true (без иконки в системном Dock)
- **Bundle ID:** настраивается через Xcode (PRODUCT_BUNDLE_IDENTIFIER)

## Структура проекта

```
MultiDock/
├── MultiDockApp.swift              # @main, точка входа (NSApplication + AppDelegate)
├── AppDelegate.swift               # Жизненный цикл, Accessibility check, menu bar status item, signal handlers
├── DebugLog.swift                  # Файловый логгер → ~/Library/Application Support/MultiDock/debug.log
├── Models/
│   ├── DockItem.swift              # Модель: bundleId, path, order, computed icon/displayName
│   └── DockConfiguration.swift     # Конфигурация: items, iconSize, showRunningApps, autoShrink*, load/save JSON
├── Views/
│   ├── DockPanelWindow.swift       # NSPanel + click state machine (show→maximize→minimize cycle)
│   ├── DockPanelView.swift         # Горизонтальный layout с auto-shrink (binary search), drag & drop
│   ├── DockItemView.swift          # Иконка: hover highlight, running indicator, delegate для кликов
│   └── WindowPickerPanel.swift     # Popup: горизонтальные миниатюры окон, async загрузка
├── Controllers/
│   ├── ScreenManager.swift         # Мультимонитор: создание/удаление панелей, debounced rebuild
│   ├── WindowMover.swift           # AX API + ScreenCaptureKit: список окон, перемещение, координаты
│   ├── WindowThumbnail.swift       # ScreenCaptureKit миниатюры с NSCache, sync + async API
│   ├── AppLauncher.swift           # Запуск приложений, отслеживание запущенных, ожидание окна
│   ├── WindowGuard.swift           # AXObserver: предотвращение перекрытия окнами панели дока
│   └── SystemDockManager.swift     # Скрытие/восстановление системного Dock с backup
├── Settings/
│   └── SettingsWindowController.swift  # NSWindow: iconSize, autostart, showRunningApps, autoShrink, таблица приложений
└── Resources/
    └── Assets.xcassets
```

## Ключевые архитектурные решения

### DockPanelWindow
- `NSPanel` с `styleMask: [.borderless, .nonactivatingPanel]` — **критично: панель НЕ должна забирать фокус**
- `level: .floating`, `collectionBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary]`
- Фон: `NSGlassEffectView` с `cornerRadius = 16`, fallback на `NSVisualEffectView`
- Иконки группируются через `NSGlassEffectContainerView`
- Click state machine: одно окно → цикл [показать → развернуть → свернуть], несколько окон → WindowPickerPanel

### Auto-shrink layout (DockPanelView)
- Binary search для оптимального размещения иконок в доступной ширине экрана
- Приоритет: сначала уменьшить spacing (до -2), затем иконки (до 28px)
- Разделитель между закреплёнными и только-запущенными приложениями

### Перемещение окон (WindowMover)
- AX API: `AXUIElementCreateApplication(pid)` → `kAXWindowsAttribute`
- ScreenCaptureKit для resolving CGWindowID (match по title/frame с ±10px tolerance)
- Система координат: постоянная конвертация AX (top-left origin) ↔ NS (bottom-left origin)
- Fullscreen окна — только активировать, не перемещать
- Минимизированные — снять минимизацию перед перемещением

### WindowGuard
- AXObserver на события resize/move/create окон каждого запущенного приложения
- Polling fallback каждые 2 секунды
- Корректирует высоту окон, перекрывающих зону дока (только «максимизированные» — >85% высоты экрана)

### Системный Dock (SystemDockManager)
- При запуске: бэкап настроек в `dock-backup.json`, скрытие через `defaults write` + `killall Dock`
- При выходе: восстановление из `dock-backup.json`
- Signal handlers (SIGTERM, SIGINT) для безопасного восстановления при kill
- Orphaned backup detection с alert при запуске

### Хранение данных
- `~/Library/Application Support/MultiDock/config.json` — конфигурация (debounced save, 1 сек)
- `~/Library/Application Support/MultiDock/dock-backup.json` — бэкап настроек Dock
- `~/Library/Application Support/MultiDock/debug.log` — файловый лог
- Формат: JSON через Codable, custom decoder для обратной совместимости

## Правила разработки

- Весь UI — AppKit. НЕ использовать SwiftUI
- Delegate pattern + NotificationCenter для коммуникации между компонентами
- Без сторонних зависимостей
- Shell-команды (`defaults`, `killall`) запускать через `Process` с полными путями (`/usr/bin/defaults`)
- Accessibility: всегда проверять `AXIsProcessTrusted()` перед использованием AX API
- Screen Recording: graceful degradation — если нет разрешения, показывать окна без миниатюр
- Панель не должна забирать фокус у текущего приложения — `nonactivatingPanel`
- Координаты: помнить о разнице AX (top-left) vs NS (bottom-left) при работе с окнами

## Сборка и запуск

```bash
# Сборка
xcodebuild -project MultiDock.xcodeproj -scheme MultiDock -configuration Debug build

# Запуск
open build/Debug/MultiDock.app
```

## Документация

- `CLAUDE.md` — инструкции для AI-ассистента (этот файл)
- `ARCHITECTURE.md` — детальная архитектура, потоки данных, паттерны
- `IMPLEMENTATION_PLAN.md` — фазы реализации (все завершены)
- `multidock-spec-v3-tahoe.md` — полное ТЗ
