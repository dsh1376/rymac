## Summary

<!-- What changes and why. For a bug fix, the root cause. -->

## Risk review

- Does this change the device session, capture, or the `AA 05 01` close path?
- Does this change the firmware updater or what it writes or deletes?
- Does this change a file format, CSV header, or JSON field?
- Does this add or change user-facing text?

<!-- Answer the questions that apply, or write "None". -->

## Tests

- [ ] `make check` (localization, workflow lint, package tests)
- [ ] `make build`, and the changed screens checked in English and Chinese
- [ ] Tested on a tester (model, firmware):
- [ ] Not applicable: no device behavior changed

## Notes

<!-- Anything reviewers should look at first, or checks you could not run. -->
