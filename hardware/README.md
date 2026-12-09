# Hardware

Everything needed to build a GLYPHBOX console and its controller. The [build guide](https://toastedgreedo.github.io/glyphbox/docs/build.html) walks through it step by step.

| Folder | What's in it |
|---|---|
| [BOM.csv](BOM.csv) | Every part, with quantities and notes |
| [case/](case/) | The console case: STLs to print, and the parametric script that makes them |
| [controller/pcb/](controller/pcb/) | The controller board: KiCad project, footprints, 3D model and Gerbers ready to order |
| [controller/firmware/](controller/firmware/) | `code.py` for the Raspberry Pi Pico (CircuitPython) |
| [controller/shell/](controller/shell/) | The printed controller shell, and the scripts that build it |

## Licence

The hardware files are licensed **CC BY-NC-SA 4.0**. You can build, modify and share them, but not sell consoles, kits or parts made from them, and changes you share must use the same licence. The GLYPHBOX name and logo are covered separately, see [TRADEMARK.md](../TRADEMARK.md).

## Credits

- The controller's membrane pad shapes are adapted from Natalie the Nerd's [YAPoco](https://github.com/nataliethenerd) Game Boy Pocket reference.
- The controller uses reproduction Game Boy Pocket buttons and membranes.
