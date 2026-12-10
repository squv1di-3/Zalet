# ZALET

Програма для Windows: сирі кліпи → готове вертикальне відео 9:16 з субтитрами
для TikTok, Reels і Shorts. Усе важке працює локально й безкоштовно, Claude —
через вашу підписку Claude Pro.

## Що вже є (крок 2 з 6)

- Темна тема, бічне меню, заглушки розділів.
- Налаштування: шляхи до ffmpeg, ffprobe, whisper.cpp, моделі та Claude CLI,
  автопошук і перевірка при кожному запуску.
- Проєкти: створення, список, відкриття. Програма сама відкриває останній проєкт.
- Імпорт кліпів перетягуванням або кнопкою «+». Оригінали не копіюються.
- Для кожного кліпу у фоні: тривалість, розмір і fps (ffprobe), мініатюра
  та proxy-копія 540p для швидкого перегляду.
- Програвач 9:16 показує вибраний кліп; на таймлайні кліпи стоять підряд,
  клік вибирає кліп.
- Автозбереження кожні 30 с і при закритті вікна. Якщо світло вимкнули,
  при наступному запуску проєкт відкриється, а недороблені proxy доробляться.

## Що потрібно, щоб запустити

1. **Flutter** (встановлено в `C:\dev\flutter`).
2. **Visual Studio 2022 Community** з набором «Desktop development with C++».
   Без нього `flutter run -d windows` не збирає програму.
3. **Режим розробника Windows**: «Параметри» → «Система» → «Для розробників» →
   «Режим розробника». Потрібен для плагінів Flutter.
4. **Вільне місце на C:** хоча б 10 ГБ (Visual Studio і кеш Flutter).

Перевірити все разом:

```powershell
flutter doctor
```

Запуск:

```powershell
cd D:\zalet
flutter run -d windows
```

## Інструменти

Типово все лежить у `D:\zalet\tools`. Якщо покласти файли так, як нижче,
програма знайде їх сама; інакше вкажіть шляхи в «Налаштуваннях».

```text
D:\zalet\tools\
├─ ffmpeg\bin\ffmpeg.exe, ffprobe.exe
├─ whisper\whisper-cli.exe (і dll поруч)
└─ models\ggml-large-v3-turbo-q5_0.bin
```

### ffmpeg і ffprobe

Готова збірка для Windows: https://www.gyan.dev/ffmpeg/builds/ (архів
`ffmpeg-release-essentials.zip`). Розпакуйте вміст так, щоб вийшло
`D:\zalet\tools\ffmpeg\bin\ffmpeg.exe`.

### whisper.cpp

Релізи: https://github.com/ggml-org/whisper.cpp/releases. Для відеокарти NVIDIA
беріть архів з `cublas` у назві (працює значно швидше), інакше `whisper-bin-x64.zip`.
Розпакуйте в `D:\zalet\tools\whisper` так, щоб `whisper-cli.exe` лежав прямо там
або в підпапці `Release`.

### Модель

https://huggingface.co/ggerganov/whisper.cpp/tree/main — файл
`ggml-large-v3-turbo-q5_0.bin` (близько 550 МБ), добре розпізнає українську.
Покладіть у `D:\zalet\tools\models`.

### Claude CLI

Claude Code уже встановлений (`%USERPROFILE%\.local\bin\claude.exe`). Увійдіть
своїм Claude Pro: запустіть `claude` у терміналі й виконайте `/login`.
ZALET викликає `claude -p` і витрачає звичайні ліміти підписки.
API-ключі не потрібні.

## Де лежать дані

- Налаштування: `%APPDATA%\ZALET\settings.json` (поруч копія `.bak`).
- Проєкти відео: типово `D:\ZALET-проєкти`, змінюється в налаштуваннях.
  У папці проєкту: `project.json` (і `.bak`), `thumbs\` з мініатюрами,
  `proxy\` з копіями 540p. Файл `.session.lock` означає, що проєкт відкритий;
  якщо він лишився після запуску, програма знає, що було аварійне завершення.

## Для розробки

```powershell
flutter analyze
flutter test
```
