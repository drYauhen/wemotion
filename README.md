# motion — генератор анимированного текста с прозрачностью

Сцена описывается в YAML/JSON (текст, шрифт, пресеты анимации, тайминги),
рендерится в кадры RGBA (Pillow) и кодируется FFmpeg в форматы с альфа-каналом.

## Установка (macOS)
    brew install ffmpeg
    brew install --cask font-inter        # сцены используют Inter
    python3 -m venv .venv
    .venv/bin/pip install -r requirements.txt
    source .venv/bin/activate             # дальше команды ниже работают как есть

Рендеры складываются в `./out` и в git не попадают (см. `.gitignore`).

## Редактор (окно)
Есть оболочка на SwiftUI: слои, картинки мышью, пресеты, превью и рендер без терминала — см. [app/README.md](app/README.md).

    ./app/build_app.sh && open app/build/WeMotion.app

## Запуск из терминала
    python3 -m motion scenes/plop.yaml                       # mov + webm + превью mp4 в ./out
    python3 -m motion scenes/plop.yaml -f mov,png            # ProRes 4444 + PNG-секвенция
    python3 -m motion scenes/plop.yaml --still 1.2           # один кадр PNG для проверки

## Форматы
- `mov`  — ProRes 4444 с альфой. Основной формат для CapCut (Mac), Final Cut, DaVinci, Premiere.
- `webm` — VP9 с альфой. Маленький; Blender, OBS, браузеры.
- `png`  — PNG-секвенция. Универсально и без потерь (Blender VSE, After Effects, всё что угодно).
- `preview` — mp4 поверх цветного фона, только чтобы посмотреть.

## Слои
- `text`  — `split: chars | words | lines`, `font`, `size`, `color` или `gradient`, `stroke`, `shadow`, `tracking`, `align`
- `image` — любой PNG (например, из генератора картинок), `width`/`scale`
- `shape` — `rect | ellipse`, `size`, `radius`, `color`/`gradient`

## Анимация слоя
    in:   {preset: drop, duration: 0.9, stagger: 0.09, order: forward|reverse|center|random, easing: outBack, params: {...}}
    idle: {preset: wave, params: {...}}     # пока на экране
    out:  {preset: pop, at: 2.9, duration: 0.35, easing: inBack}

Пресеты входа: fade, slide, pop, blur_in, spin, typewriter, wipe, drop («плюх»), rise.
Idle: wave, float, pulse, shake. Easing: см. `motion/easing.py`.

Новый пресет — функция с декоратором в `motion/presets.py`:

    @enter("zoom_out", easing="outExpo")
    def zoom_out(p, k):
        s = 1 + 2 * (1 - p)
        return {"sx": s, "sy": s, "opacity": p}

Шрифт задаётся именем файла без расширения (ищется в ./fonts, ~/Library/Fonts, /Library/Fonts,
/System/Library/Fonts) или путём к .ttf/.otf.
