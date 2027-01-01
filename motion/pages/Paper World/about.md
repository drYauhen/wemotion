# Paper World: muted paper things that fill the frame

Clocks or photo frames of pastel paper, drawn by code: no pictures to find or cut out. They tick with the beats of the song that is heard there, calmly. One page, a layer of type `video` with `page`, 1920 x 1080. Two scenes, a picture of each comes with this page:
- `landscape` (`landscape.jpg`): the things stand behind each other like hills up to the sky. A background, for people cut out of a clip.
- `window` (`window.jpg`): one large thing is the border of a window, the middle is transparent. A clip lies under it, in a circle.

What the things are is the setting `thing`, and every scene takes every thing. `colors` is the mood. Keep both the same in one video.

## Take the template, not the page
The templates `Paper Landscape` and `Paper Window` have it all in place: the page, the clips, the cutting out, the circle and its color. `use_template` with the clips for the places, then change `thing` and `colors` in the page layer.
The places are `People`; `Outside` and `In the window`. What stands in `Outside` is shown a second time before the window, cut out, so that the people pass in front of its border. Change the time in the clip (`from`) or its size on both layers.

## By hand
1. `add_files` with the folder `{folder}`: it gives `page: {folder: assets/paper-world}`.
2. `{type: video, name: Landscape, width: 1920, position: [960, 540], page: {folder: assets/paper-world, values: {scene: landscape, thing: clocks, colors: lilac evening}}}`

The circle under a window is 1080 px wide where `size` is 1280, and has the same middle as `x`, `y`.

## Good to know
- `moves` is how much they sway and hop: 0.5 is calm, 1 is lively, 0 stands still. `pace` is how many minutes the hands go with a beat.
- In a window a long hand can pass over a face. `hands: at the rim` keeps the middle free, `none` has no hands.
- It is made for 16:9. In 9:16 a template stands whole and small in the middle.
- A new thing is one more entry in `things.js` with the same three drawings (`body`, `over`, `ring`) and its name in `options` of `thing`. That is a change of the program: ask the person.
