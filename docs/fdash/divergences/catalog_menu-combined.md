# Catalog menu / combined (`/menu/combined`): differences from the web

One line per difference: what the web does, what Flutter does, why. Web reference: MadarDashboard
`feat/combined-categories` @ `488fa7b1`. The page was ported from the web's source and tests; the two
were not compared side by side in a running app (no walk was run), so this list holds only what the
code shows.

| Row | Web | Flutter | Why |
|---|---|---|---|
| MENU-CMB-015 re-seed | The edit dialog resets its form whenever it opens or the row object it was given changes, edited or not. | An untouched edit dialog re-seeds from the list's newer copy; once the person edits, it keeps their values. | SPEC re-seed rule (a form seeded from cached data follows a background refresh until edited). |
| MENU-CMB-014 form state | React Hook Form in the dialog component. | A Riverpod `Notifier` (`combinedFormProvider`), no `setState`. | The owner's house rule for new Flutter forms. Same fields, same complaints. |
