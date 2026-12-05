<p align="center">
  <img src="assets/images/icon.png" alt="Логотип ElyClash" width="128" height="128">
</p>

<h1 align="center">ElyClash</h1>

<p align="center">Прокси-клиент на базе mihomo для Android, Windows, macOS и Linux</p>

<p align="center">
  <a href="#скачать">Скачать</a> ·
  <a href="#быстрый-старт">Быстрый старт</a> ·
  <a href="docs/panel-headers.md">Для провайдеров</a> ·
  <a href="CHANGELOG_RU.md">Что нового</a> ·
  <a href="README_EN.md">English</a> ·
  <a href="README_ZH.md">简体中文</a>
</p>

Подключите свою подписку или локальный Clash YAML, выберите сервер и управляйте тем, какой трафик идёт через прокси. ElyClash продолжает проект FlClashX. В именах установочных файлов сохраняется префикс `FlClashX` для совместимости с обновлениями.

## Возможности

- **Подписки и профили.** Импорт по ссылке, из локального YAML или по QR-коду на Android. В карточке подписки видны остаток трафика, срок действия и ссылка на поддержку, если провайдер передаёт эти данные.
- **Маршрутизация.** Правила mihomo, группы прокси, проверка задержки и просмотр активных соединений. На десктопе можно использовать системный прокси или TUN.
- **Главный экран под себя.** Настраиваемый набор карточек и расширенный дашборд, где могут отображаться логотип сервиса, выбранный сервер, объявления и кнопки продления подписки.
- **Android и Android TV.** Плитка быстрого подключения, выбор приложений для VPN и интерфейс для управления с пульта. Профиль можно передать с телефона на телевизор по QR-коду.
- **Два ядра в зависимости от платформы.** Windows x64 использует Elysium-Core. Windows ARM64, Android, macOS и Linux используют Prizrak-Core. Оба ядра основаны на mihomo.

## Скачать

Установочные файлы и контрольные суммы SHA-256 доступны в [GitHub Releases](https://github.com/elysiumorg/ElyClash/releases).

| Платформа | Пакеты | Что выбрать |
| --- | --- | --- |
| Android и Android TV | APK для ARM64, ARMv7, x86_64 и универсальный APK | Для большинства телефонов подойдёт `arm64-v8a`. Если архитектура неизвестна, возьмите универсальный APK. |
| Windows | Установщик `.exe` и портативный `.zip` для x64 и ARM64 | Выберите архитектуру своего ПК. |
| macOS 12+ | DMG для Apple Silicon и Intel | Перенесите приложение в «Программы». Для первого запуска сборки с подписью ad-hoc используйте контекстное меню → «Открыть». |
| Linux | AppImage, `.deb`, `.rpm` для x64 и ARM64, пакеты Arch в стабильных релизах | Для TUN используйте установленный системный пакет. Для AppImage сначала выдайте файлу право на запуск через `chmod +x`. |

Встроенное обновление для Android, Windows, macOS и Linux AppImage получает версию и файлы из S3-манифеста. [Формат манифеста и порядок публикации](docs/app-updates.md)

## Быстрый старт

1. Откройте **Профили → Добавить** и вставьте URL подписки или выберите локальный YAML-файл. На Android можно отсканировать QR-код.
2. Выберите профиль. В разделе **Прокси** при необходимости проверьте задержку и выберите сервер из группы.
3. Включите подключение на главном экране. На Android подтвердите системный запрос на создание VPN. Для TUN на Linux подтвердите установку системной службы.

<details>
<summary>Если Linux не выдаёт права для TUN</summary>

Из своей пользовательской сессии выполните команду для установленного пакета. Для работы TUN хелпер должен находиться в каталоге, принадлежащем root.

```bash
# Arch
sudo /usr/lib/flclashx-elysium/FlClashXHelperService install

# Debian / Ubuntu (.deb)
sudo /opt/FlClashX/FlClashXHelperService install

systemctl status flclashx-helper.service
```

</details>

### Ссылки и автоматизация

Чтобы открыть импорт подписки из браузера, используйте `elyclash://install-config?url=<закодированный URL подписки>`. Схемы `clash://`, `clashmeta://`, `flclash://`, `flclashx://` и `clashx://` тоже поддерживаются.

На Android для автоматизации можно использовать действия `com.follow.clashx.action.START`, `com.follow.clashx.action.STOP` и `com.follow.clashx.action.TOGGLE`.

## Для провайдеров

Через HTTP-заголовки подписки можно передать имя и логотип сервиса, остаток трафика, срок действия, объявления, ссылки на поддержку и продление. Заголовки `flclashx-*` также задают оформление, запасные адреса панели и манифест обновлений. [Полная документация с шаблоном панели](docs/panel-headers.md) · [Справочник по заголовкам `flclashx-*`](docs/flclashx-headers.md)

## Сборка из исходников

Понадобятся Flutter, Go и Rust. Версии Flutter и Go указаны в [конфигурации CI](.github/workflows/build.yaml). Десктопные сборки выполняются на соответствующей ОС. Для Android нужны Android SDK и NDK, для Windows-установщика — Inno Setup 6, для macOS DMG — Xcode и Node.js.

```bash
git clone https://github.com/elysiumorg/ElyClash.git
cd ElyClash
flutter pub get
dart setup.dart android
```

Для десктопа запустите `dart setup.dart` без указания платформы. Готовые пакеты появятся в `dist/`. Параметры сборки доступны через `dart setup.dart --help`.

## Обратная связь

Сообщайте об ошибках и предлагайте улучшения в [GitHub Issues](https://github.com/elysiumorg/ElyClash/issues).

ElyClash основан на [FlClashX](https://github.com/flclashx/FlClashX) и [FlClash](https://github.com/chen08209/FlClash). Исходный код распространяется под лицензией [GPL-3.0](LICENSE).
