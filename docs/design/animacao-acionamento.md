# Lumiere activation animation: reference (19/12/2026)

Inspiration: Siri's activation animation on iPadOS 27. Apple's frames are not included in the repository.

## What happens in the reference (frame-by-frame analysis)
1. **Drop:** a drop of “liquid glass” emerges from the center of the screen's top edge as if dripping from the bezel.
   - The junction at either side curves inward like surface tension (metaball/goo effect).
   - The drop grows as the finger pulls downward.
2. **Separation:** the drop darkens, detaches from the edge, and becomes a dark rounded pill.
3. **Expansion:** the pill widens into the “Search or Ask” bar with a text field and microphone icon. The background blurs and the keyboard slides up.
4. **Exit:** the sequence reverses. The pill shrinks, becomes a drop again, and is drawn back into the top edge.
5. Each transition is short (under 1 s), using a gentle, restrained spring.

## Adaptation for the Mac (proposal)
- **Origin:** the MacBook notch, or the center of the menu bar on Macs without a notch (iMac or Mac mini with external display). The drop “drips” from the notch.
- **Triggers:** wake word, shortcut, or click on the menu bar icon.
  - With voice activation, the drop appears already listening, with a waveform inside the pill.
  - With the shortcut, it expands into the text field.
- **Pill states:** listening, thinking, and acting (like Benson's pills), morphing between states rather than cutting abruptly.
- **During an action:** the pill can shrink back toward the notch to avoid covering the screen the agent is using. It never appears in the app's own captures.
- **Requirements:**
  - SwiftUI and AppKit with macOS 26 Liquid Glass.
  - Material and blur fallback on macOS 14 and 15.
  - Respect Reduce Motion (use a simple fade instead).
