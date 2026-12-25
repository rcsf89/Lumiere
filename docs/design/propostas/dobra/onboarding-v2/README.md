# Dobra · A glass arrow

Open [index.html](index.html) in Safari on a Mac. Keep the three style and script files beside the HTML. The prototype runs directly from disk. For comparison, open the [first version](../onboarding/index.html) in another tab.

The idea begins with the gesture of pointing. The arrow is already moving as it enters the scene. When it slows, the tip turns first. The tail passes behind it, revealing the darker side of the glass. For a moment the two faces form a V. The ribbon rises, touches the center of the bar, and leaves a drop. The window emerges from that drop.

## Trying it

- The opening lasts about 4.5 s. Click the scene or press Esc to skip. Drag the header and move the pointer over the edge of the panel.
- The bottom bar groups **Replay opening**, **Dark mode**, **Reduce motion**, **Reduce transparency**, and **Sound**. Sound starts off. Enable it before replaying to hear the opening. If the system already reduces motion, turn reduction off in the prototype and replay to see the flight.
- Tab and Shift-Tab move between controls. Use Space or Return on a button. Esc returns from the editor or provider menu and closes the window during the steps. Replay restarts only the demonstration.
- Grant the first three permissions to continue. To see the moving wave, grant microphone access too and choose **Experimentar a voz** (try voice). Try downloading, canceling, and selecting Parakeet Ultra.
- Under **Decisão** (Decision), open Jev and save the example configuration. Alternatively, continue in local mode. Under **Texto** (Text), use **+** to add a provider. Drag the handle or focus it and press ↑ and ↓.
- Press ⌥ and Space or click the illustrated keys. In the test, choose **Testar “abre a Calculadora”**. After the result, choose **Concluir** and let the window return to the notch on its own.

Everything happens in page memory. Permissions, microphone, the 630 MB download, models, keys, connections, shortcut, and Calculator are all simulations. The key field is read-only. Even Jev's second test is free and offline here. The page does not capture the screen, listen to the microphone, or change the Mac.

## Guidance for native implementation

| Stage | What you see | How to reproduce it on a Mac |
| --- | --- | --- |
| Background | Gray folds with ridges and fine grain provide points of reference for refraction. | Draw the scene in a Canvas and cache one texture per size and appearance. This landscape belongs to the demo. On the desktop, use the system material for the real background. |
| Flight and fold, 0 to 2.1 s | The straight shaft bends, the reverse side appears, and a reflection travels along the ribbon. Seven fine threads trace previous positions. | Animate the control points of two Dobra paths with the same damped spring as `flight`. Composite the front, thickness, and back in Core Animation layers. Use perspective, a moving highlight mask, and delayed `track` samples for the trail. |
| Landing, 2.1 to 3 s | The ribbon recedes and disappears beneath the bar. Contact creates a short ripple. | Use the existing overlay to convert the center of the notch to panel coordinates. On displays without a notch use the center of the bar. Animate the ripple in the space immediately below the anchor. |
| Drop, 3 to 4.53 s | A glass bridge narrows until it releases a drop. Width and height settle at slightly different times. | Use Lumiere's drop geometry. Interpolate the center, semiaxes, and outline radius. In Metal, blend the distances to the edge and drop with a smooth minimum. Anchor the window's glass with `GlassEffectContainer` and `glassEffectID`. |
| Optics | The rim magnifies and displaces the background. The reflection follows the pointer. The center stays readable. | On macOS 26 use `glassEffect`. On 14 and 15 use `NSVisualEffectView` material. For the demo's own artwork, port the fragment from `glass.js` to `ShaderLibrary` and `layerEffect` with three samples displaced along the edge normal. Use `onContinuousHover` for the lighting direction. Keep text outside the shader. |
| Step change | The previous face recedes and the next lines up. The glass compresses and regains its shape. Brand mark, indicator, and action stay in the panel. | Layer both faces in a ZStack with `rotation3DEffect`, opacity, and a spring. Use shared identities for common elements. Deform only the drawn glass while the window frame stays still. |
| Welcome | The cursor flips Thursday to Friday and sets the clock to 10 a.m. | Rotate the page about its top edge with the back hidden, and synchronize the hands using a `KeyframeAnimator`. Apply subtle parallax to the group. |
| Permissions | The badge lights up and the ring gains a segment with each grant. | Animate `trim` on the arc and scale on the badge only after the flow confirms the state. Keep status labels for VoiceOver. |
| Voice | Lines with different phases form a liquid wave. The card shows download progress and separates downloading from selecting. | Draw on Canvas with smoothed amplitude from the authorized microphone. Consume `ParakeetModelManager.states` and enable **Usar** only in `.ready`. Preserve model attribution. |
| Providers | Switching functions reorganizes the content. The handle moves the primary and backup providers. | Use `groupedForUI()` and `move(providerID:toIndex:)` with drag, keyboard, and accessibility actions. Wire both compatible formats, presets, and model listing to the Runtime. For Jev, reserve the billable call for an explicit click with a cost notice. |
| Shortcut | The keys drop 115 ms apart. Key travel reduces their shadow. | Draw faces and sides in SwiftUI. Use `KeyframeAnimator` on entry and local press/release events during this step. |
| Test | The cursor presses 6, ×, 7, and =. The display shows 42. | Animate through the centers of the illustrated keys. In the app, show the reward according to the real flow test's result. Keep the Runtime completion rules. |
| Exit | After the badge, the panel returns to the drop in about 1.16 s. A final touch at the notch ends the motion. | Run the opening function in reverse from the window's current position. Close the temporary surface and leave the existing pill ready. |
| Optional sound | Brief tones mark contact, keystrokes, and results. | Synthesize short envelopes with AVAudioEngine, off by default. |

The web shader samples only the local artwork. On the Mac, refraction of other windows is the system's responsibility. The app's Metal code should only sample layers drawn by Lumiere. The appearance over the desktop depends on the system material and the user's background.

## Size, accessibility, and verification

The composition measures 864 × 554 reference points and scales down to fit. Only the area between header and footer scrolls. In the app, constrain the panel to the screen's `visibleFrame` and separate the ScrollView from the actions. Expanding content should not resize the window.

The prototype reads motion and transparency preferences when available. Reduce motion replaces the flight with a short fade, suppresses parallax, and displays the calendar demonstration already completed. Reduce transparency makes the panel solid. Without WebGL 2, the prototype uses a simplified CSS material. Controls retain button and field semantics, visible focus, and accessible labels.

Frames were checked in WKWebView with local files, in light and dark appearances, with WebGL 2 and the CSS fallback. The 940 × 610 run included nine additional providers, scrolling to the last backup, fixed footer position, simulated keys, and both accessibility reductions. Frame inspection does not measure refresh rate on an M1 or replace a VoiceOver session.
