# Stage: player and visuals

`scripts/build-player.sh <dir>` writes index.html from `assets/player.html`. Never
hand-edit index.html: verify.sh fails when it differs from a fresh build. The
template already handles the Start gesture, one audio element, Prev/Play/Next,
keyboard, progress, missing-audio errors with Retry, transcript/sources panels,
reduced motion, and offline file:// use.

Your job here is optional per-slide visuals: `visuals/<slide-id>.html`, an inert
HTML/SVG/CSS fragment placed beside the bullets.

Rules (build-player.sh enforces the first two):
- No `<script>`, `<iframe>`, event-handler attributes, `javascript:` URLs, or any
  network URL (src/href/url()/@import). Images must be inline SVG or data: URIs.
- No `</template>` inside a fragment.
- Use useful diagrams and readable charts with labeled units, not decoration.
  Inline `<style>` is allowed; scope selectors under a class unique to the slide.
- Use colors via the page variables so dark mode works: `var(--ink)`,
  `var(--muted)`, `var(--line)`, `var(--accent)`, `var(--panel)`.
- Step reveals: add `data-at="0.4"` (fraction of the slide's narration, 0–1) to
  any element; it fades in when audio reaches that point and follows pause/seek.
  Slide-level cues are approximate; never imply word-level timing.
- CSS animations inside a visual pause with the narration automatically. Keep
  them restrained; reduced-motion users see the final state.
- Give SVGs `role="img"` and an `aria-label` or `<title>`.

Rebuild after any change to deck.json, audio or visuals:

    scripts/build-player.sh <dir>
