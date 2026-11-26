# YapChat

Android-клиент с чатами, профилями и лентой публикаций. Для локального запуска используется Supabase в Docker. Микросервис персонализации находится в отдельном репозитории. [README yap-algorithm](https://github.com/ManuScript07/yap-algorithm/tree/main)

## Запуск на чистом Windows

Для демонстрации приложение входит в локальный тестовый аккаунт. Облачные ключи, аккаунт Яндекса, ключ подписи APK и GPU для этого сценария не требуются.

Установите Git, Node.js 22 LTS или новее с npm и Docker Desktop с Linux-контейнерами. Для Android установите Flutter 3.47.8 stable (Dart 3.13.7), Android Studio с Android SDK Platform 37, Platform-Tools и актуальными Command-line Tools. Добавьте `flutter` и `adb` в `PATH`. Зависимости Android, включая NDK, Gradle загружает при первой сборке после принятия лицензий. [Flutter и Android SDK](https://docs.flutter.dev/platform-integration/android/setup) · [Supabase CLI](https://supabase.com/docs/guides/local-development/cli/getting-started)

1. Запустите Docker Desktop. Откройте PowerShell и выполните команды из нового каталога. Для приватного репозитория потребуется доступ к исходникам. Из архива поставки откройте каталог `Yap_chat` и начните с `Copy-Item`.

   ```powershell
   git clone --branch dev https://github.com/ManuScript07/Yap-chat.git Yap_chat
   Set-Location Yap_chat
   Copy-Item .env.example .env
   npm.cmd ci
   flutter doctor --android-licenses
   flutter doctor -v
   flutter pub get --enforce-lockfile
   ```

2. Поднимите локальную Supabase. Команда применит миграции из `supabase/migrations`. При первом запуске Docker загрузит образы. Для демонстрации нужны свободные порты 54321 для API и 54322 для базы.

   ```powershell
   .\node_modules\.bin\supabase.cmd start --exclude 'studio,postgres-meta,edge-runtime,logflare,vector,mailpit'
   .\scripts\pagination-lab.ps1 seed
   .\scripts\pagination-lab.ps1 seedFeed
   .\scripts\pagination-lab.ps1 verifyFeed
   ```

   `verifyFeed` проверяет по 65 публикаций в каждой из трёх вкладок, включая отсутствие пропусков и дублей на страницах 20, 20, 20 и 5. `seedFeed` также добавляет готовые примеры фото для просмотра.

3. Запустите Android-эмулятор или подключите телефон с USB-отладкой. Подтвердите разрешение на отладку на телефоне. Если устройств несколько, добавьте к команде `run` параметр `-Device` с идентификатором из первой колонки `adb devices -l`.

   ```powershell
   adb devices -l
   .\scripts\pagination-lab.ps1 run -DebugBuild
   ```

   Скрипт пробрасывает локальный API через `adb reverse`, запускает Flutter и подставляет сессию тестового аккаунта. Откройте «реки», переключите вкладки и пролистайте ленту. В «друнах» и чатах тоже будут тестовые записи. Геолокация для ленты «рядом» берётся из тестового набора.

## Рекомендации и завершение работы

Для просмотра ленты достаточно локальной Supabase. Чтобы проверить подготовку новых персональных рекомендаций и обработку новых фото, запустите воркеры по разделу [«Связка с приложением YapChat»](https://github.com/ManuScript07/yap-algorithm/tree/main#связка-с-приложением-yapchat) в README `yap-algorithm`.

`Ctrl+C` завершает `flutter run` в его окне. Команда ниже останавливает локальную Supabase и сохраняет тестовые данные. Запустите её из корня приложения.

```powershell
.\node_modules\.bin\supabase.cmd stop
```

Если PowerShell блокирует локальные скрипты, разрешите их запуск в текущем окне командой `Set-ExecutionPolicy -Scope Process RemoteSigned` и повторите команду.

## Лицензия

Авторский код проекта распространяется по [PolyForm Noncommercial License 1.0.0](LICENSE). Лицензия разрешает некоммерческое использование, изменение и распространение кода на её условиях. Для коммерческого использования за пределами разрешений лицензии требуется отдельное согласие правообладателя.

Права на логотипы YAP, YapChat и «Пуньк», включая их варианты на экране приветствия, в иконках и заставках, зарезервированы. Уведомления об объёме лицензии и сторонних материалах находятся в [NOTICE](NOTICE).
