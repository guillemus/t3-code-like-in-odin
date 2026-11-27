# fast-t3code

This is **not** [T3 Code](https://github.com/pingdotgg/t3code). It's an experimental view written in [Odin](https://odin-lang.org/), nothing more.

## Build

The UI uses [dui](https://github.com/guillemus/dui), vendored in `libs/dui`. Needs macOS and [mise](https://mise.jdx.dev).

```sh
mise run libs:sync  # build ~/projects/dui (or $DUI_DIR) and copy it into libs/dui
mise run dev        # build unoptimized and open the app
mise run run        # build optimized and open the app
```

Import dui as `import "libs:dui"`. Change dui in its own repo, then run `mise run libs:sync`.
