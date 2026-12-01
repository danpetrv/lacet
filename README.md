![Lacet](assets/banner.png)

# Lacet

**English** · [Русский](README.ru.md)

**Lacet** («Ляссе») is a reading app for jailbroken Kindles, built on
[KOReader](https://koreader.rocks). It brings books from Russian book services —
Yandex Books (Яндекс Книги) and LitRes (Литрес) — into one library. You pick books where you
are used to, in the service's phone app or on its website, or right on the Kindle, in the search
and the showcases of both services, and read them on the Kindle. The
reading position goes both ways, to the very letter: put the phone down, pick up the Kindle,
and the page is where you stopped.

A ляссе is the ribbon bookmark sewn into a book's spine (from French *lacet*, "lace, braid").
<!-- old-name -->
Until version 0.9.0 (December 2026) the app was called Pereplet («Переплёт»).
<!-- /old-name -->

The app's interface is in Russian.

> **Work in progress.** It installs, updates itself over the air, signs in to Yandex Books and
> LitRes, shows both libraries as one, searches both services and shows their showcases, opens
> their books and keeps the reading position in step with the phone. Notes and shelves come next:
> see the [roadmap](#-roadmap).

- [📦 Install](#-install), [upgrading from 0.8.x or earlier](#upgrading-from-08x-or-earlier)
- [📚 Yandex Books](#-yandex-books)
- [📗 LitRes](#-litres)
- [🔎 Search and showcases](#-search-and-showcases)
- [📖 Reading](#-reading): [the reading screen](#the-reading-screen), [the place you read to](#the-place-you-read-to)
- [🌙 Sleep, settings, the shade](#-sleep-settings-the-shade)
- [🧭 Roadmap](#-roadmap)
- [🔒 Privacy](#-privacy)
- [📝 About LitRes](#-about-litres)
- [🔨 Development](#-development)
- [🚀 Releasing](#-releasing)
- [📄 License](#-license)

## 📦 Install

You need a jailbroken Kindle with hard-float firmware (5.16.3 or newer) and
[KUAL](https://www.mobileread.com/forums/showthread.php?t=203326). Tested on a Kindle
Paperwhite 12 and a Kindle Basic 2024.

1. Download `lacet-kindlehf.zip` from the [latest release](../../releases/latest).
2. Connect the Kindle to a computer and unpack the archive into the root of its drive: this
   adds `extensions/lacet` and `documents/lacet.sh`.
3. Eject the Kindle. Start the app from KUAL («Ляссе») or with the «Ляссе» shortcut among your
   books.

It ships its own copy of KOReader, so it does not interfere with an installed KOReader or other
KOReader-based apps. Only one of them can run at a time.

From then on the app updates itself: once a day, when Wi-Fi is on, it looks for a new release,
downloads it and installs it on the next start. If a new version fails to start, the start
after that brings the previous one back.

Each service is optional: connect one, the other or both in Settings → «Аккаунт».

### Upgrading from 0.8.x or earlier

<!-- old-name -->
Version 0.9.0 lives in new folders, so an older copy does not update to it over the air: it
says «Вышла версия …: установите её вручную». Install it anew:

1. Start the old version once more with Wi-Fi on, so the last reading positions reach the
   services. The place in a LitRes book outside your subscription is kept only on the Kindle
   and does not move over.
2. Connect the Kindle to a computer and delete `extensions/pereplet` and
   `documents/pereplet.sh`. Keep your own sleep picture from the `pereplet-screensaver` folder:
   put it into `lacet-screensaver`, then delete the old folder.
   If you used the app as a plugin of your own KOReader, delete `plugins/pereplet.koplugin`
   and the `pereplet` folder in KOReader's folder.
3. Install as above, then sign in to Yandex Books and LitRes again. The library and the
   reading positions come back from the services; books download again when opened.
<!-- /old-name -->

## 📚 Yandex Books

Settings → «Аккаунт» → «Яндекс Книги» → «Войти». The Kindle shows a QR code: scan it with the
phone camera, sign in to Yandex there, and type the code Yandex shows on the phone. The session
renews itself; if it ever ends, the library stays on screen and the settings say «Сессия
истекла».

Your Yandex books show up in the library marked «Я». On its first opening a book downloads
whole — «Скачиваю книгу… 12 из 30» — and then opens all of it, with pages. «Читать сейчас» opens
it as soon as its first chapters are in: the rest downloads while you read, and a chapter that is
still on its way says «Глава загружается…» until it comes. «Отмена» closes the window and the
book goes on downloading. A downloaded book opens at once and without Wi-Fi.

## 📗 LitRes

Settings → «Аккаунт» → «Литрес» → «Войти», then the email and the password of your LitRes
account. The app keeps both on the Kindle (see [Privacy](#-privacy)): a LitRes session ends now
and then, and the app signs in again by itself. If the password has changed meanwhile, the
settings say «Сессия истекла» and the library stays on screen.

LitRes books join the same library, marked «Л»: what you are reading, the books you bought, the
ones you finished and the ones you put aside («Отложено», shown as «хочу прочитать») — text books
only, no audiobooks and no PDFs. The line under a LitRes book says how you have it: «17% · по
подписке» or «куплена». A new book is found with the search or on the showcase, or started on
the phone: opened there, it shows up on the Kindle.

A LitRes book downloads whole (an FB3 file, a few megabytes) and then opens without Wi-Fi. When
LitRes puts out a new edition of a book, the Kindle downloads it the next time you open the book
with Wi-Fi and opens it at the phone's place; a position from an older edition that does not fit
the new one is taken by its percent.

When the subscription ends, or a book leaves it, a downloaded book still opens and reads: it is
marked «вне подписки», and its place stays on the Kindle — nothing about it goes to LitRes, so
the phone does not see it. A book that was not downloaded is greyed out and says «Недоступно».
Once the subscription is back, the place goes to the phone again by itself. Bought books are not
affected.

## 🔎 Search and showcases

«Поиск» searches every service you are signed in to at once. The results come in blocks, one per
service: «Яндекс Книги ›» and «Литрес · 41 ›» (with the number of books when the service tells
it), two or three of the best in each; «›» opens the service's full list, page by page. Yandex
finds books, serials, series and authors; an author or a series opens its books, a serial is not
read here yet («Сериалы — в следующих версиях»). LitRes shows only what you can read — by the
subscription or bought; what only a purchase gives is behind «Ещё N — только покупка ›», pale and
without «Читать». Without network the block says «Нет сети».

«Витрины» shows the showcase of one service at a time, with «Яндекс Книги | Литрес» at the top to
switch (the choice is kept). Each section is a row of covers; «›» opens all of it, page by page.
LitRes has «Рекомендуем вам», «Новинки по подписке» and «Популярное по подписке»; once the
subscription is over, the last two give way to «Подписка Литреса закончилась». Without network the
showcase loaded last is shown, marked «Показана сохранённая витрина».

A tap on a found book opens its card: the cover, the annotation, the author and the series as
links, and the buttons. «Читать» opens the book and puts it in the library on the Kindle at once
(at Yandex it is added to your library first, as the phone app does); a book already there says
«Продолжить · 17%». «Хочу прочитать» puts the book on Yandex's «Хочу прочитать» or LitRes's
«Отложено». A Yandex book outside your subscription says «Недоступна по вашей подписке».

Only these two buttons write to your account, and only when pressed; searching, the showcases and
the cards only read. Nothing is ever bought from the app. Books in your library open at once, as
before, without a card.

## 📖 Reading

«Читаю» puts the books of both services in one row, the latest read first. Below it are all
books and the finished ones.

### The reading screen

It works as in the Yandex Books app: the left and right thirds turn pages, a tap in the middle
(or at the top) brings up the panels — the book and the way back, the chapter with the pages left
in it, a slider, the progress, and «Оглавление», «Заметки», «Поиск», «Текст». «Текст» sets the
light and its warmth, the font and its size, spacing, margins, alignment, hyphenation and how
pages turn.

### The place you read to

It goes to the service, so the phone opens the book there; read without Wi-Fi, it waits on the
Kindle and goes when the network is back. A book opened on the Kindle for the first time opens
where you left it on the phone. If you have read further (or back) on the phone since, the Kindle
asks when you open the book or wake it up: «Эту книгу читали на другом устройстве. Там 42%,
здесь 17%. Перейти туда?» — «Перейти» goes to that very letter, «Остаться» keeps your place
here and sends it to the phone.

## 🌙 Sleep, settings, the shade

Settings → «Сон» chooses what the Kindle shows while it sleeps: the cover of the last book opened
(«На весь экран» fills the screen and cuts what is over — top and bottom, only the bottom or
only the top; «Целиком» shows all of it; «Растянуть» stretches it to the screen), your own
picture, the page you were on, or the Kindle's own sleep screen; and after how many minutes it
goes to sleep. For your own picture, put a JPEG or PNG into the `lacet-screensaver` folder in
the root of the Kindle's drive: the newest one is shown, and with the folder empty the book's
cover is. On a Kindle with ads the sleep screen is always the Kindle's own.

Settings → «Чтение»: the clock on the page, page-turn animation, the dark theme and how often the
screen flashes clean.

A swipe down anywhere in the app pulls down the shade: airplane mode, Wi‑Fi, the dark theme,
«Синхр.» (the library and reading positions, now), «Все настройки», and the light with its warmth.

The ⏻ button at the top of the settings asks what to do: «Выйти из приложения», «Сон» (sleep
now, with the chosen sleep screen) or «Выключить устройство» (turn the Kindle off; with a cover or
your own picture chosen for sleep, that picture stays on the screen of the switched-off Kindle).

KOReader's own updates are off in the app: Lacet updates itself together with the KOReader it
was tried on.

## 🧭 Roadmap

- One library across services: «Читаю», all books, finished, on the device, shelves.
- Yandex Books: what the official app has — the showcase and search for books, authors and
  series (done), shelves in the search and your own shelves, serials, notes and quotes with sync,
  uploading your own files.
- LitRes: search and the showcase within the subscription (done); notes and quotes.
- A service can stay unconnected: without a LitRes sign-in nothing of LitRes shows, and the
  other way round.
- No audiobooks, no purchases from the app.

## 🔒 Privacy

Everything stays on the Kindle, in `extensions/lacet/home`: settings, downloaded books and the
sign-in data of the services (a file each, `lacet/accounts/yandex.json` and `litres.json`): the
Yandex tokens, and for LitRes the session and the password, so that the app can sign in again by
itself. The Kindle's drive is FAT32 and has no file permissions: anyone who connects the Kindle
to a computer can read these files. Signing out of a service removes its sign-in data.

The app talks only to the book services you sign in to (and the servers of their covers) and to
GitHub, for updates.

## 📝 About LitRes

LitRes has no public API for third-party readers with subscription books. Lacet uses the
same endpoints as the LitRes website, on behalf of your account. This is unofficial: the
service may change them or restrict the account. Use at your own risk.

## 🔨 Development

The plugin is `lacet.koplugin` (Lua 5.1 / LuaJIT), in layers: `core` (pure logic), `app`,
`infra` (network, storage, background jobs), `providers` (one per service), `reader`, `ui`,
`platform` (app mode, start-up, updates). Modules are always namespaced:
`require("lacet.<layer>.<name>")`.

```sh
sh scripts/bootstrap-luajit.sh                     # LuaJIT into .tools/
.tools/luajit/bin/luajit tests/run.lua             # unit and contract tests
for t in tests/shell/*_test.sh; do sh "$t"; done   # start-up, updates, packaging
sh scripts/check-namespace.sh && sh scripts/check-name.sh   # module names; the old name is gone
bun test tests/release                             # release notes script
bun scripts/cover/make-cover.ts                    # shortcut cover (scripts/cover/cover.svg) into scriptlet/lacet.sh
sh tests/ui/run.sh <koreader-linux>/lib/koreader /tmp/ui   # real KOReader under xvfb (needs bun)
```

The UI scenarios run against a mock of both services (`tests/mock/`), with small books of our
own as fixtures.

## 🚀 Releasing

The package needs the Yandex OAuth client id: CI takes it from the `YANDEX_CLIENT_ID` secret
(register your own app at oauth.yandex.ru for a fork). Without it `scripts/package.sh` stops,
unless `LACET_ALLOW_NO_CLIENT_ID=1` (a package that cannot sign in to Yandex).

Commit subjects follow `feat:` / `fix:` / `docs:` / `ci:` / `build:`. A release is a tag:

```sh
git tag -a v0.7.0 -m v0.7.0 && git push origin v0.7.0
```

CI runs the checks, builds `lacet-kindlehf.zip`, the update archive and its manifest, and
publishes a GitHub release with notes built from the commits.

## 📄 License

[MIT](LICENSE). Icons from [Lucide](https://lucide.dev) (ISC, see
`lacet.koplugin/lacet/icons/LICENSE.lucide`); the cover uses PT Serif (SIL OFL, see
`scripts/cover/fonts/OFL.txt`).
