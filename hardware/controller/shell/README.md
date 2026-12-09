# Controller shell

Two printed halves that close around the controller board with four M2.5 screws. Every post on the front half stops 0.4 mm short of the board (`POST_GAP`), so the halves close even if the print grows a little.

| File | What it is |
|---|---|
| `stl/glyphbox_bottom_shell.stl` | Back half: standoffs the board rests on, screw holes, magnet pocket. Ready to print |
| `stl/glyphbox_top_shell.stl` | Front half: D-pad and button openings, the membrane mounts, USB notch, screw bosses. Ready to print |
| `build_merged_stl.py` | Builds both STLs (needs `trimesh manifold3d shapely numpy`) |
| `build_controller_shell.py` | The same shell as a Fusion 360 script, for editing |

## The membrane mounts

The top shell holds the reproduction Game Boy Pocket parts with:

- **Collars** around the D-pad (24.6 mm) and each button (9.8 mm), which guide the button flanges.
- **Flange-stop pads** under the face at z 7.15, which set how far the buttons stand proud.
- **A bridge and a rib** between the A and B collars.
- **Four tapered posts** that locate the membranes on the board.

They're original parametric geometry in `build_merged_stl.py`. Every size is a named value at the top of the mounts section, so you can adjust a fit and rebuild.

## Licence

The files in this folder are CC BY-NC-SA 4.0, like the rest of the hardware.
