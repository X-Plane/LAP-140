<h1 align="center">LAP 140</h1>
<p align="center">Autopilot for X-Plane 12</p>

<br>

<p align="center"><img src="docs/gallery/hero.jpg" width="80%" alt="The LAP 140 in low sun, with HDG, VS and ALT ARM on the display"></p>
<p align="center">The Bendix/King KAP 140, rebuilt for X-Plane 12. Every picture of our unit here is taken in the sim.</p>

<br>
<br>

## Real and ours

<br>

<table align="center">
<tr>
<td width="50%"><img src="docs/gallery/real.jpg" width="440" alt="A real Bendix/King KAP 140 in low sun, showing 10,000 ft"></td>
<td width="50%"><img src="docs/gallery/ours.jpg" width="440" alt="The LAP 140 in X-Plane from a similar angle, showing 10,000 ft"></td>
</tr>
<tr>
<td align="center">A real KAP 140, in a Diamond DA42.<br><sub>Photo: <a href="https://commons.wikimedia.org/wiki/File:Garmin_G1000_Diamond_DA-42.jpg">Garmin G1000 Diamond DA-42</a> by Matthew Piatt, Wikimedia Commons, <a href="https://creativecommons.org/licenses/by-sa/2.0">CC BY-SA 2.0</a> (cropped and enlarged).</sub></td>
<td align="center">Ours, in X-Plane 12.<br><sub>Same altitude, similar angle.</sub></td>
</tr>
</table>

<br>

<p align="center"><img src="docs/gallery/front.jpg" width="65%" alt="The LAP 140 seen straight from the front"></p>
<p align="center">Straight from the front, by day.</p>

<br>
<br>

## Worn in

<br>

<p align="center"><img src="docs/gallery/scratches.jpg" width="65%" alt="Dust and fine scratches on the display window, seen from the side"></p>
<p align="center">Dust and fine scratches on the window.</p>

<br>

<table align="center">
<tr>
<td width="50%"><img src="docs/gallery/knob.jpg" width="344" alt="The double altitude knob in low sun"></td>
<td width="50%"><img src="docs/gallery/keys.jpg" width="306" alt="The UP, DN and ALT keys with worn lettering"></td>
</tr>
<tr>
<td align="center">Knurling you can count.</td>
<td align="center">Lettering worn as on an old unit.</td>
</tr>
</table>

<br>
<br>

## The display

<br>

<p align="center"><img src="docs/gallery/all_segments.jpg" width="65%" alt="The self test with every segment lit"></p>
<p align="center">177 segments, each drawn on its own. The self test lights them all.</p>

<br>

<p align="center"><img src="docs/gallery/segments.jpg" width="50%" alt="Close-up of the digits 8,500 on the display"></p>
<p align="center">Up close, behind the dust on the window.</p>

<br>

<p align="center"><img src="docs/gallery/day_dusk_night.jpg" width="65%" alt="The LAP 140 from the front by day, at dusk and at night"></p>
<p align="center">Day, dusk and night. The brightness follows the light around it.</p>

<br>
<br>

## In the hand

<br>

<p align="center"><img src="docs/gallery/preselect.gif" width="560" alt="The altitude on the display goes from 5,000 to 8,500 as the knobs turn"></p>
<p align="center">Large knob for the thousands, small knob for the hundreds.</p>

<br>

<p align="center"><img src="docs/gallery/capture.gif" width="560" alt="At night: VS with ALT ARM on the display, then ALT alone"></p>
<p align="center">Close to the altitude, ALT takes over from VS and ARM goes out.</p>

<br>
<br>

## Why trust it

<br>

- Sized from Bendix/King's installation manual.
- Segment shapes measured from the factory figures, and most characters checked against film of real units.
- Worked the way the Pilot's Guide describes, then tested in the sim.
- Where it differs from the real unit, or has not been tested, [the manual](LAP140_Manual.pdf) says so.

<br>
<br>

## Get it

<br>

**[Download](https://github.com/X-Plane/LAP-140/releases)** · **[Read the manual](LAP140_Manual.pdf)**

For aircraft authors:

1. Copy this folder to `<aircraft>/plugins/xlua/scripts/custom_device_KAP140/`. The folder needs that name.
2. In Plane Maker, attach `3D/KAP140.obj`, `KAP140_screen.obj` and `KAP140_lens.obj` at the same position, in this order: the lens must be drawn after the screen. In the Miscellaneous Objects dialog, set the lighting of `KAP140_lens.obj` to glass, the same as the aircraft's own inside cockpit glass. Make `KAP140.obj` clickable.
3. On the autopilot page, set the specific autopilot to **KAP 140 w/ alt presel**. With any other autopilot type the unit only displays. X-Plane has only one autopilot, so fit only one panel that commands it. Set the HNAV course to OBS if the aircraft has an HSI, or to HDG if it has a plain directional gyro.
4. Load the aircraft. The only line of the unit in `Log.txt` should be `[KAP140] enabled` with a number; any other `[KAP140]` line reports a problem.

Without an HSI, set the OBS to the course as well as the heading bug before you press NAV, APR or REV. Otherwise the aircraft can turn the wrong way.

GPS was tried with X-Plane's GNS 530 and with our own GTN 750 and GNX 375 for X-Plane. Whether APR follows a glidepath, and when to press it, depends on the GPS: see With the GPS in [the manual](LAP140_Manual.pdf).

Needs X-Plane 12 with the XPLM Panel Graphics API, and the xLua 2.0 runtime in the aircraft. Tested on X-Plane 12.5.0, Windows only, in one Cessna 172. There are no sounds: no disconnect tone and no altitude tone.

Released under the X-Plane Add-on License, version 1.0 (see [LICENSE](LICENSE)): you may use, modify and redistribute it, but only in X-Plane or as part of an X-Plane add-on. Bendix/King is a trademark of its owner; this license grants no rights to it. The photo of the real unit (`docs/gallery/real.jpg`) is not covered by it: it stays under CC BY-SA 2.0, credited above.
