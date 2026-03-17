# App Launcher — Техническое задание

## Обзор

App Launcher — полноэкранная панель запуска приложений (аналог Launchpad из macOS Sequoia), интегрированная в MultiDock. Отображается как иконка в доке. При клике открывает полноэкранный оверлей с сеткой приложений поверх затемнённого рабочего стола. Дизайн — Liquid Glass (macOS 26 Tahoe).

---

## 1. Интеграция с доком

### 1.1 Иконка в доке

- App Launcher представлен как **виртуальный DockItem** со специальным `bundleId = "com.multidock.launcher"`.
- Иконка: системный SF Symbol `square.grid.2x2` (как Launchpad в Sequoia), отрисованный в NSImage 512×512 с фоном-градиентом.
- Позиция в доке настраивается точно так же, как обычное приложение — drag & drop, кнопки ↑↓ в настройках.
- Индикатор «запущено» не отображается (это не приложение).

### 1.2 Включение/отключение

- В `SettingsWindowController` → вкладка General: чекбокс **"Show App Launcher in Dock"**.
- При включении: виртуальный DockItem добавляется в `configuration.items` (по умолчанию — первая позиция).
- При отключении: удаляется из `configuration.items`.
- Состояние хранится в `DockConfiguration.data.showLauncher: Bool` (default: `false`).

### 1.3 Обработка клика

- В `DockPanelWindow.didClickItem`: проверка `bundleId == "com.multidock.launcher"`.
- Если Launcher уже открыт на каком-либо экране — закрыть.
- Если закрыт — открыть на текущем экране (где была нажата иконка).
- Option+Click и Right-Click не имеют специальных действий (нет окон для управления).

---

## 2. Полноэкранный оверлей

### 2.1 Окно (LauncherPanel)

- **Класс:** `LauncherPanel: NSPanel` (по аналогии с `WindowPickerPanel`).
- **styleMask:** `.borderless`, `.nonactivatingPanel` — **не забирает фокус** у текущего приложения.
- **level:** `.floating + 2` (выше дока и WindowPickerPanel).
- **collectionBehavior:** `.canJoinAllSpaces`, `.fullScreenAuxiliary`.
- **Размер:** весь экран (`screen.frame`), **включая область под доком**.
- **Фон:** полупрозрачный затемнённый слой (`NSVisualEffectView` с `.dark` appearance, `alphaValue = 0.85`) + blur.
- **Анимация появления:** fade-in 0.25 сек (`NSAnimationContext`).
- **Анимация закрытия:** fade-out 0.2 сек, затем `orderOut`.

### 2.2 Контент-область

Поверх затемнённого фона — **Liquid Glass контейнер** с содержимым:

```
┌─────────────────────────────────────────────────────┐
│                                                     │
│     ┌──────────────────────────────────────┐        │
│     │  🔍 Search...                        │ ← Glass│
│     └──────────────────────────────────────┘        │
│                                                     │
│     ┌──────┐  ┌──────┐  ┌──────┐  ┌──────┐         │
│     │ Icon │  │ Icon │  │ Icon │  │ Icon │         │
│     │ Name │  │ Name │  │ Name │  │ Name │         │
│     └──────┘  └──────┘  └──────┘  └──────┘         │
│                                                     │
│     ┌──────┐  ┌──────┐  ┌──────┐  ┌──────┐         │
│     │ Icon │  │ Icon │  │Folder│  │ Icon │         │
│     │ Name │  │ Name │  │ Name │  │ Name │         │
│     └──────┘  └──────┘  └──────┘  └──────┘         │
│                                                     │
│     ┌──────┐  ┌──────┐                              │
│     │ Icon │  │ Icon │                              │
│     │ Name │  │ Name │                              │
│     └──────┘  └──────┘                              │
│                                                     │
│                   ● ○ ○                ← Page dots  │
│                                                     │
└─────────────────────────────────────────────────────┘
```

---

## 3. Сетка приложений

### 3.1 Источник данных

- **Сканирование при открытии:** `/Applications`, `/Applications/Utilities`, `/System/Applications`, `~/Applications`.
- Результат кэшируется в `LauncherConfiguration` (отдельная модель, не `DockConfiguration`).
- При повторном открытии — инкрементальное обновление (добавить новые, убрать удалённые, сохранить порядок).
- Приложения, у которых нет `bundleIdentifier` — игнорируются.
- Приложения с `LSUIElement = true` — включаются (пользователь может их удалить вручную).

### 3.2 Layout сетки

- **Размер иконки:** 64×64px (фиксированный, не зависит от настроек дока).
- **Подпись:** имя приложения, `NSTextField`, `.systemFont(ofSize: 11)`, `.labelColor`, `.byTruncatingTail`, max 2 строки, ширина = ширина ячейки.
- **Размер ячейки:** 96×108px (64 иконка + 8 отступ + 36 текст).
- **Spacing между ячейками:** 24px horizontal, 20px vertical.
- **Отступы от краёв:** 60px horizontal, 80px top (под search), 60px bottom (над page dots).
- **Количество колонок и строк:** вычисляется динамически из размера экрана.
  ```
  cols = floor((screenWidth - 2*60) / (96 + 24))
  rows = floor((screenHeight - 80 - 60 - 40) / (108 + 20))
  itemsPerPage = cols * rows
  ```

### 3.3 Страницы (пагинация)

- Если приложений больше, чем `itemsPerPage` — разбивка на страницы.
- Переключение: **свайп трекпадом** (horizontal scroll gesture), **стрелки ←→**, клик на page indicator dots.
- Анимация: горизонтальный сдвиг контента, 0.3 сек, `curveEaseInOut`.
- **Page indicator:** ряд точек внизу, текущая страница — залитая точка (`NSColor.white`), остальные — полупрозрачные (`0.4 alpha`). Каждая точка 8×8px, spacing 8px.
- При одной странице — dots не отображаются.

### 3.4 Отображение иконки приложения

- `NSWorkspace.shared.icon(forFile: path)` — системная иконка.
- Размер `NSImageView`: 64×64, `scaleProportionallyUpOrDown`.
- Hover: лёгкое увеличение (`NSAnimationContext`, scale 1.08, 0.15 сек) + Liquid Glass подложка (NSGlassEffectView, cornerRadius 14).
- Press: масштаб 0.95 на 0.1 сек, затем запуск.
- Нет индикатора «запущено» — Launcher показывает все установленные приложения.

---

## 4. Поиск

### 4.1 Поле поиска

- **NSSearchField** внутри Liquid Glass контейнера (NSGlassEffectView, cornerRadius 10, высота 36px).
- Ширина: min(480, screenWidth - 200) px.
- Placeholder: "Search" (локализация не требуется для MVP).
- Позиция: по центру горизонтально, top = 30px от верха оверлея.
- Фокус: поле **не получает фокус** автоматически при открытии (чтобы не перехватывать горячие клавиши). Фокус получает при начале печати (первый KeyDown с printable character направляется в search field).

### 4.2 Фильтрация

- По мере ввода текста — мгновенная фильтрация (реактивно, без задержки).
- Поиск по: `displayName` (имя приложения), `bundleId`.
- Case-insensitive, diacritics-insensitive (`localizedCaseInsensitiveContains`).
- Результаты отображаются в той же сетке (без пагинации при поиске — одна страница).
- Если 0 результатов — текст "No Results" по центру, `.secondaryLabelColor`, `.systemFont(ofSize: 16)`.
- При очистке поиска — возврат к полной сетке с текущей страницей.

### 4.3 Клавиатурная навигация при поиске

- **Enter**: запустить первое приложение из результатов и закрыть Launcher.
- **Escape**: если поле не пустое — очистить поле. Если пустое — закрыть Launcher.
- **↑↓←→**: перемещение по сетке результатов (подсветка текущего).

---

## 5. Папки

### 5.1 Создание папки

- **Drag & drop:** перетащить иконку приложения на другую иконку → создать папку, содержащую оба приложения.
- Визуальная индикация при наведении: целевая иконка получает Liquid Glass highlight (увеличение + подложка с повышенной непрозрачностью).
- Drop zone: при удержании >0.5 сек над иконкой — автоматическое создание папки.
- Имя папки по умолчанию: определяется по категории приложений (`LSApplicationCategoryType`). Если категории нет или разные — "New Folder".

### 5.2 Отображение папки

- Иконка папки: **Liquid Glass контейнер** (NSGlassEffectView, cornerRadius 14, размер 64×64) с миниатюрной сеткой иконок внутри (до 4 иконок 2×2, каждая 24×24, spacing 4px).
- Если приложений > 4 — показывать первые 4.
- Подпись: имя папки (редактируемое).

### 5.3 Раскрытие папки

- Клик на папку → анимированное раскрытие:
  - Popup-окно: **NSPanel** (аналог WindowPickerPanel, но vertical grid).
  - Фон: NSGlassEffectView с cornerRadius 20.
  - Позиция: привязана к месту папки в сетке, сдвинута вверх. Clamped к границам экрана.
  - Размер: auto, зависит от количества приложений (сетка 4 колонки max, иконки 56×56).
  - Заголовок: имя папки, editable NSTextField. Клик — редактирование.
  - Анимация: scale-in от 0.8 до 1.0 + fade-in, 0.2 сек.
- Закрытие: клик вне папки, Escape, клик на другой элемент.
- Drag & drop внутри папки: переупорядочивание.
- Drag из папки наружу: удаление из папки (если осталось 1 приложение — папка распадается).

### 5.4 Drag в/из папки

- Drag приложения в открытую папку — добавить в папку.
- Drag приложения из папки наружу — убрать из папки, поместить в общую сетку.
- Если в папке осталось 0 приложений — папка автоматически удаляется.
- Если 1 — папка распадается, приложение возвращается в сетку.

---

## 6. Drag & Drop

### 6.1 Внутренний drag (переупорядочивание)

- Long press (0.3 сек) на иконке → начало drag.
- Визуальный feedback: иконка «отрывается» от сетки (увеличение до 1.1 scale, тень, alpha 0.85).
- Остальные иконки раздвигаются, показывая место вставки (анимация 0.2 сек).
- Drop: иконка плавно встаёт на новое место.
- Drag между страницами: при перетаскивании к краю экрана (зона 60px) — переключение страницы после 0.5 сек удержания.

### 6.2 Удаление из Launcher

- При drag: в нижней части экрана (над доком) появляется зона удаления — текст "Remove" с иконкой ✕ в Liquid Glass контейнере.
- Drop в эту зону → удалить приложение из Launcher (не деинсталляция!).
- Анимация: иконка уменьшается в точку + puff-эффект (масштаб → 0 + fade).
- Приложение можно вернуть: оно появится при следующем сканировании `/Applications` (если не добавлено в exclusion list).

### 6.3 Drag из Finder

- Drag .app файла из Finder в открытый Launcher → добавить приложение в сетку (в позицию drop).
- Валидация: только `.app` бандлы с `bundleIdentifier`.

---

## 7. Модель данных

### 7.1 LauncherConfiguration

Отдельный файл конфигурации: `~/Library/Application Support/MultiDock/launcher-config.json`.

```swift
struct LauncherConfiguration {
    struct Data: Codable {
        var version: Int = 1
        var items: [LauncherItem] = []      // Плоский список + папки
        var excludedBundleIds: [String] = [] // Удалённые пользователем
        var lastScanDate: Date? = nil
    }
}
```

### 7.2 LauncherItem

```swift
enum LauncherItem: Codable, Identifiable {
    case app(LauncherApp)
    case folder(LauncherFolder)

    var id: String { ... }
    var order: Int { get set }
}

struct LauncherApp: Codable {
    let bundleId: String
    let path: String
    var order: Int

    // Computed:
    var displayName: String
    var icon: NSImage
}

struct LauncherFolder: Codable, Identifiable {
    let id: String          // UUID
    var name: String
    var items: [LauncherApp]
    var order: Int
}
```

### 7.3 Связь с DockConfiguration

- `DockConfiguration.data.showLauncher: Bool` — отображать ли иконку Launcher в доке.
- Виртуальный `DockItem` с `bundleId = "com.multidock.launcher"` создаётся/удаляется программно.
- `LauncherConfiguration` — независимая модель, своя персистентность.
- Сохранение: debounced (1 сек), как в `DockConfiguration`.

---

## 8. Жизненный цикл

### 8.1 Первый запуск

1. При включении настройки "Show App Launcher" → первое сканирование `/Applications`.
2. Приложения сортируются по `localizedName` (A→Z).
3. Сохраняется `launcher-config.json`.
4. Иконка Launcher появляется в доке.

### 8.2 Последующие запуски

1. Загрузка из `launcher-config.json`.
2. Инкрементальное обновление при открытии:
   - Новые `.app` (которых нет в items и нет в excluded) → добавить в конец.
   - Удалённые `.app` (path не существует) → убрать из items.
   - Существующие — сохранить порядок и папки.

### 8.3 Закрытие

- Клик вне контента (на затемнённый фон).
- Нажатие Escape (если search field пуст).
- Повторный клик на иконку Launcher в доке.
- Клик на приложение (после запуска).
- Hot key: настраиваемый (будущая фича, не MVP).

---

## 9. Liquid Glass дизайн

### 9.1 Компоненты с Liquid Glass

| Элемент | Реализация |
|---------|-----------|
| Поле поиска (контейнер) | `NSGlassEffectView`, cornerRadius 10 |
| Hover-подложка иконки | `NSGlassEffectView`, cornerRadius 14, появляется при mouseEntered |
| Иконка папки (фон) | `NSGlassEffectView`, cornerRadius 14 |
| Popup папки | `NSGlassEffectView`, cornerRadius 20 |
| Зона удаления | `NSGlassEffectView`, cornerRadius 12 |
| Page dots (контейнер) | `NSGlassEffectView`, cornerRadius 10, pill-shape |

### 9.2 Fallback (если NSGlassEffectView недоступен)

- `NSVisualEffectView` с `.hudWindow` material, `.behindWindow` blending.
- Тот же cornerRadius.
- Паттерн уже реализован в `DockPanelWindow`.

### 9.3 Цветовая схема

- Фон оверлея: тёмный blur, `NSVisualEffectView(.dark)`, alpha 0.85.
- Текст: `.labelColor` (адаптивный к light/dark mode).
- Подписи приложений: `.labelColor`, alpha 0.9.
- Page dots: белые, активная — alpha 1.0, неактивные — alpha 0.4.
- Hover highlight: через glass, не цветовой.

---

## 10. Keyboard & Gesture поддержка

| Действие | Способ |
|----------|--------|
| Открыть Launcher | Клик на иконку в доке |
| Закрыть | Escape / клик вне / повторный клик на иконку |
| Поиск | Начать печатать (keyDown перенаправляется в search field) |
| Навигация по сетке | ←↑→↓ стрелки |
| Запуск выбранного | Enter |
| Переключение страниц | Свайп трекпадом / стрелки у края сетки / клик на dots |
| Открыть папку | Enter на выбранной папке / клик |
| Закрыть папку | Escape / клик вне |

---

## 11. Настройки

В `SettingsWindowController` → вкладка General, добавить:

```
☐ Show App Launcher in Dock
```

При включении:
- Первое сканирование приложений.
- Добавление виртуального DockItem в позицию 0 (перед всеми приложениями).
- Иконка появляется в доке на всех мониторах.

При отключении:
- Удаление виртуального DockItem.
- `launcher-config.json` сохраняется (не удаляется — порядок и папки сохранены).

---

## 12. Файловая структура (новые файлы)

```
MultiDock/
├── Models/
│   ├── LauncherItem.swift           # LauncherApp, LauncherFolder, LauncherItem enum
│   └── LauncherConfiguration.swift  # Загрузка/сохранение, сканирование, merge
├── Views/
│   ├── LauncherPanel.swift          # NSPanel: полноэкранный оверлей
│   ├── LauncherGridView.swift       # NSView: сетка иконок, пагинация, drag & drop
│   ├── LauncherItemView.swift       # NSView: одна иконка + подпись
│   ├── LauncherFolderView.swift     # NSView: иконка папки (mini-grid)
│   └── LauncherFolderPopup.swift    # NSPanel: popup раскрытой папки
└── Controllers/
    └── LauncherManager.swift        # Управление: open/close, scan, state
```

---

## 13. Фазы реализации

### Фаза 1 — MVP (базовый Launcher)
- `LauncherConfiguration` + `LauncherItem` модели
- `LauncherPanel` с затемнённым фоном
- Статическая сетка иконок (без пагинации — scroll)
- Клик → запуск приложения → закрыть Launcher
- Настройка в General tab
- Виртуальный DockItem в доке

### Фаза 2 — Навигация и поиск
- Пагинация + page dots
- Свайп трекпадом между страницами
- Поле поиска + фильтрация
- Клавиатурная навигация (стрелки + Enter + Escape)

### Фаза 3 — Drag & Drop
- Внутреннее переупорядочивание
- Зона удаления
- Drag из Finder
- Drag между страницами

### Фаза 4 — Папки
- Создание папок (drag app на app)
- Отображение папки (mini-grid иконок)
- Popup раскрытия папки
- Drag в/из папки
- Автоимя по категории

### Фаза 5 — Полировка
- Анимации (appear/dismiss, hover scale, page transition)
- Liquid Glass на всех компонентах
- Инкрементальный scan при открытии
- Edge cases (приложение удалено во время работы, пустая папка и т.д.)

---

## 14. Ограничения и решения

| Проблема | Решение |
|----------|---------|
| Launcher не должен забирать фокус | `nonactivatingPanel` — как все панели в проекте |
| Перекрытие с системным Dock | Системный Dock скрыт (SystemDockManager) |
| Много приложений (~200+) | Пагинация, ленивое создание views только для текущей страницы |
| Иконки грузятся медленно | `NSWorkspace.icon(forFile:)` кэшируется системой; при необходимости — async prefetch |
| Координаты на нескольких мониторах | Launcher открывается на экране, где нажата иконка (`screen` из `DockPanelWindow`) |
| Сохранение порядка при обновлении | Merge-стратегия: новые → в конец, удалённые → убрать, остальные — на месте |
