[![tests](https://github.com/Metadrop/ddev-aljibe-assistant/actions/workflows/tests.yml/badge.svg)](https://github.com/Metadrop/ddev-aljibe-assistant/actions/workflows/tests.yml) ![project is maintained](https://img.shields.io/maintenance/yes/2026.svg)
![GitHub Release](https://img.shields.io/github/v/release/Metadrop/ddev-aljibe-assistant)

## Aljibe assistant

Aljibe-assistant is an addon to add an interactive setup process for a Drupal project based on Aljibe.

It allows to select which ALjibe extensions to use (DDEV addons), which version of Drupal to install, provide a base theme, etc.

Whatever the install profile, the assistant sets `/user/login` as the home page, so anonymous users do not get a 403 on it.

When Playwright is selected, the assistant runs `ddev configure-playwright`, so the tests do not need `ddev setup`, and offers to install the browsers with `ddev install-playwright`. In `--auto` mode it only says how to install them.

Visit **[Aljibe ddev addon](https://github.com/Metadrop/ddev-aljibe)** to know more about Aljibe.
