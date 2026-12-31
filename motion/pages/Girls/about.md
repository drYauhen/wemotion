# Girls: drawn heroines that dance

Ready characters, drawn by code from simple shapes: no pictures to find or cut out, no AI. One girl = one transparent clip, a layer of type `video` with `page`. She dances on the beats of the song that is heard there,
for as long as the layer lasts. All girls of one style look like one cartoon, and hair, colors, clothes, shoes and manner make each one somebody else.

**Three styles**, a picture of each comes with this page (`thin line.jpg`, `paper shapes.jpg`, `color bands.jpg` beside this file): twelve girls, under each what she is set to. Look at them before you choose, the names alone say little.
- `thin line`: tiny head, arms, legs and neck of one dark line, a huge skirt. The color lies a little beside the line, as in an old print. Light, funny, elegant; reads best on a plain light ground.
- `paper shapes`: long legs, small head, flat colors. `look` draws her of folded triangles, of circles, or as only the dress (her skin is whatever lies behind her).
- `color bands`: the 1960s and 70s, hair and clothes of colored bands that move on. The largest wardrobe: trousers, overall, skirt and top, dress, poncho, each of any `length` (trousers of length 0 are shorts).

(This `Thin Line` is how a girl is drawn. The style of the same name for `change_style`, and the look of lyrics, are the letters, frames and ribbons that go with her.)

## Put one in
1. `add_files` with the folder `{folder}`, **once** in a project: it gives `page: {folder: assets/girl}`. All girls of the project use this one folder. Without the tools: copy the folder into `assets/` of the project.
2. A layer for each girl:

       {type: video, name: Ruby, width: 860, position: [960, 560], start: 0, duration: 8, page: {folder: assets/girl, values: {style: thin line, hair: high ponytail, hairColor: "#B5462A",
        dress: A-line, pattern: plain, color: "#F0427F", second: "#FFC93C", shoes: go-go boots, boots: "#FFF8EC", manner: cool}}}

3. `look`. The first time a clip is made it takes some seconds. Her picture is 1000 x 1200 with room for arms and jumps: at `width: 860` she is about 800 px tall.

Always write `style`: without it she is of `paper shapes`. A setting that her style does not have changes nothing, the check says so: do not leave it there and believe that it works.

## From a photo or a film to a drawn girl
A likeness in these styles is not in the face. It is what somebody would call out about her from far away. Look at several pictures of her and write down, in this order:
1. **Hair**: length and outline first, then what is special (tied, bangs, parted, curls). Take the nearest of the twelve. **Color**: a little stronger and flatter than in the photo, one clear color, not the average of light and shadow.
2. **The outline of her clothes**: wide or narrow, where it ends. Then its main color, a second color, and whether it has a pattern.
3. **Shoes** and their color, and one thing she is known by, if the style has it (a flower, earrings, glasses).
4. **Manner**: `cool` holds poses, `playful` jumps and kicks, `flowing` swings slowly, `just standing` is nearly still. `energy` makes it larger or smaller.

Then put her drawing beside the photo and ask: would somebody who knows her say who it is? When not, change hair and outline before anything else.

**One heroine in several outfits** (she is the same person all through the story): keep `style`, `hair`, `hairColor`, `line`, `ink`, `skin`, `face` the same in all of them, mostly `manner`, too. Change only clothes, colors and shoes.
Set her up once, show her to the person, and copy her layer for the next outfit. Keep to one style in one video.

**What there is not**
- `thin line`: no shorts, no trousers, no mini. The shortest are `full` and `A-line`, about to the knee; `long` goes nearly to the floor. The skin has no color, the face is always light and the eyes are closed.
- `paper shapes`: dresses only, `A-line` and `narrow` are short ones.
- No swimsuit in any style, no other body, age or man, no turning head on demand. She wears shorts in the film and the style is `thin line`: take the nearest dress in the color of the shorts and tell the person.
- Something is missing that the story cannot do without? Say it to the person. Do not change the drawing (`*.js`) in secret; it would also be another girl than in the next project.
