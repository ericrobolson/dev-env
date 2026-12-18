# Web: Chromium through Playwright

For Next.js, React, Phoenix, and anything else that runs in a browser, including the web UI of an Electron or Tauri app if it runs on its own.

Run `bash SKILL/scripts/setup-web.sh` once. Then write `RUN/scripts/cases.mjs`:

```js
import { runCase, expect } from 'SKILL/scripts/web.mjs';   // absolute path
const RUN = '/absolute/run/folder';

await runCase(RUN, 'Valid coupon lowers the total', {
  expected: 'SAVE10 takes 10% off and the discount line appears',
  context: { baseURL: 'http://localhost:3000' },           // any Playwright context option
}, async ({ page, shot }) => {
  await page.goto('/cart');
  await page.getByLabel('Coupon').fill('SAVE10');
  await page.getByRole('button', { name: 'Apply' }).click();
  await expect(page.getByTestId('total')).toHaveText('$90.00');
  await shot('Discount line added', page.getByTestId('discount'), page.getByTestId('total'));
});
```

`runCase` records the video, writes `case.json`, and turns a thrown error into a failed case with a screenshot of that moment. `shot(title, ...locators)` takes a screenshot and boxes each locator exactly. Running a case again under the same name replaces it.

- Sign in once, save `storageState`, and pass it through `context`, so videos show the feature and not the login.
- For realtime features, the callback also gets `browser`: open a second context for the other user and keep the recorded `page` on the side where the effect appears.
- Read the `errors` in each `case.json`. Console errors and 5xx responses do not fail a case by themselves; decide whether they matter.

## Stack notes

- **API plus separate front end** (such as Elixir with React): start both, point the front end at the local API, and test through the front end.
- **Phoenix LiveView:** wait for `.phx-connected` before the first click; events sent earlier are lost. Set up the test or dev database with the project's own Mix tasks.
- **Next.js and other server-rendered React:** the page is visible before it is hydrated, and early clicks do nothing. Wait for something that only appears or works after hydration. If the dev server's first compile makes the video slow, load the route once before recording.
