# Contributing to LiteZapp

Issues and pull requests are welcome in English, Portuguese or Spanish.

## Before you start

- For a large change, open an issue first so the approach can be discussed.
- Read [AGENTS.md](AGENTS.md). Its accessibility, translation and code rules apply to people too.

## What every change needs

- **Accessibility:** every control has a name, works with the keyboard alone and is announced correctly. Test with NVDA
  when you change the interface.
- **Translation:** every text the user sees or hears ships in Portuguese, English and Spanish, through `t()`.
  Run `python tools/check_translations.py` to find texts that were left out.
- **English code:** new code and comments are in English. Older Portuguese code is renamed only when its area is
  refactored.
- **Tests:** run `python tools/run_tests.py`, and add tests for rules that do not need a window.

Never include real phone numbers, messages, logs with personal data or access tokens in issues, tests or commits.

## License

By contributing, you agree that your contribution is licensed under `GPL-3.0-or-later`, like the rest of LiteZapp.
