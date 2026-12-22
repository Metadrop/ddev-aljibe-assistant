#!/usr/bin/env bats

# Unit tests for functions in commands/host/includes/create_project.
#
# These tests call the functions directly, so they do not need DDEV and run in
# seconds.

setup() {
  set -eu -o pipefail
  TEST_BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
  export BATS_LIB_PATH="${BATS_LIB_PATH}:${TEST_BREW_PREFIX}/lib:/usr/lib/bats"
  bats_load_library bats-assert
  bats_load_library bats-support
  bats_load_library bats-file

  # shellcheck disable=SC2155
  export DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." >/dev/null 2>&1 && pwd)"

  # create_project sources aljibe_includes, which is provided by the
  # ddev-aljibe add-on, from its own folder. Copy it next to an empty stub.
  export INCLUDES_DIR="${BATS_TEST_TMPDIR}/includes"
  mkdir -p "${INCLUDES_DIR}"
  cp "${DIR}/commands/host/includes/create_project" "${INCLUDES_DIR}/"
  touch "${INCLUDES_DIR}/aljibe_includes"
}

# Runs parse_arguments with the given arguments and prints the parsed values.
#
# A timeout makes a regression to an endless loop fail instead of hanging.
parse() {
  # shellcheck disable=SC2016
  run timeout 5 bash -c '
    source "${INCLUDES_DIR}/create_project"
    parse_arguments "$@"
    echo "name=[${PROJECT_NAME:-}] core=[${PROJECT_CORE:-}] profile=[${INSTALL_PROFILE:-}] extensions=[${PROVIDED_ALJIBE_EXTENSIONS:-}] auto=[${AUTO}]"
  ' _ "$@"
}

@test "options that need a value fail when it is missing" {
  for option in -n --name -c --core -e --extensions -p --profile; do
    parse "$option"
    assert_equal "$status" 1
    assert_output --partial "Error: option $option requires a value."
  done
}

@test "options that need a value do not take the next option as value" {
  for option in --name --core --extensions --profile; do
    parse "$option" --auto
    assert_equal "$status" 1
    assert_output --partial "Error: option $option requires a value."
  done
}

@test "options with values are parsed" {
  parse --auto --name myproject --core 10 --profile standard --extensions Metadrop/ddev-newman,ddev/ddev-adminer
  assert_success
  assert_output --partial "name=[myproject] core=[10] profile=[standard] extensions=[Metadrop/ddev-newman,ddev/ddev-adminer] auto=[1]"
}

@test "short options with values are parsed" {
  parse -a -n myproject -c 11 -p minimal -e NONE
  assert_success
  assert_output --partial "name=[myproject] core=[11] profile=[minimal] extensions=[NONE] auto=[1]"
}

@test "flags that skip a step say so" {
  parse --install --git
  assert_success
  assert_output --partial "Drupal will NOT be installed"
  assert_output --partial "Git repository will NOT be initialized"
}

@test "invalid core version fails" {
  parse --core 12
  assert_equal "$status" 1
  assert_output --partial "Error: Invalid Drupal core version."
}

@test "unknown option fails" {
  parse --does-not-exist
  assert_equal "$status" 1
  assert_output --partial "Error: Unknown option --does-not-exist"
}

# Puts a sed that follows BSD (macOS) rules for -i first in PATH: "-i EXT"
# takes the next argument as the backup suffix and "-iEXT" an attached one.
# It then runs GNU sed with the equivalent options.
fake_bsd_sed() {
  local stub_dir="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "${stub_dir}"
  cat > "${stub_dir}/sed" <<EOF
#!/bin/bash
if [ "\$1" = "-i" ]; then
  suffix="\$2"
  shift 2
elif [[ "\$1" == -i* ]]; then
  suffix="\${1#-i}"
  shift
fi
exec $(command -v sed) "-i\${suffix}" "\$@"
EOF
  chmod +x "${stub_dir}/sed"
  export PATH="${stub_dir}:${PATH}"
}

# Runs os_custom_sed on a file in an empty folder and checks the result.
check_os_custom_sed() {
  local work_dir="${BATS_TEST_TMPDIR}/work"
  mkdir -p "${work_dir}"
  echo "default_site: self" > "${work_dir}/aljibe.yaml"

  # shellcheck disable=SC2016
  run bash -c '
    source "${INCLUDES_DIR}/create_project"
    os_custom_sed "s/self/myproject/g" "$1"
  ' _ "${work_dir}/aljibe.yaml"
  assert_success

  run cat "${work_dir}/aljibe.yaml"
  assert_output "default_site: myproject"

  # No backup or other stray files are left next to the edited file.
  run ls -A "${work_dir}"
  assert_output "aljibe.yaml"
}

@test "os_custom_sed edits in place without leaving backups (GNU sed)" {
  check_os_custom_sed
}

@test "os_custom_sed edits in place without leaving backups (BSD sed)" {
  fake_bsd_sed
  check_os_custom_sed
}

# Runs grumphp_setup in a temporary project with a ddev stub that logs calls.
run_grumphp_setup() {
  local stub_dir="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "${stub_dir}"
  export DDEV_CALLS_LOG="${BATS_TEST_TMPDIR}/ddev-calls.log"
  : > "${DDEV_CALLS_LOG}"
  printf '#!/bin/bash\necho "$*" >> "${DDEV_CALLS_LOG}"\n' > "${stub_dir}/ddev"
  chmod +x "${stub_dir}/ddev"

  # shellcheck disable=SC2016
  PATH="${stub_dir}:${PATH}" GIT_CEILING_DIRECTORIES="${BATS_TEST_TMPDIR}" run bash -c '
    source "${INCLUDES_DIR}/create_project"
    grumphp_setup
  '
}

@test "grumphp_setup sets up hooks in a git repository" {
  export DDEV_APPROOT="${BATS_TEST_TMPDIR}/project"
  mkdir -p "${DDEV_APPROOT}"
  git -C "${DDEV_APPROOT}" init -q

  run_grumphp_setup
  assert_success

  run cat "${DDEV_CALLS_LOG}"
  assert_output "exec grumphp git:init"
}

@test "grumphp_setup removes the hooks folder left by GrumPHP outside a git repository" {
  export DDEV_APPROOT="${BATS_TEST_TMPDIR}/project"
  mkdir -p "${DDEV_APPROOT}/.git/hooks"
  touch "${DDEV_APPROOT}/.git/hooks/pre-commit"

  run_grumphp_setup
  assert_success
  assert_output --partial "Not a git repository"
  assert_dir_not_exists "${DDEV_APPROOT}/.git"

  run cat "${DDEV_CALLS_LOG}"
  assert_output ""
}

@test "grumphp_setup keeps other .git contents outside a git repository" {
  export DDEV_APPROOT="${BATS_TEST_TMPDIR}/project"
  mkdir -p "${DDEV_APPROOT}/.git/hooks"
  touch "${DDEV_APPROOT}/.git/something-else"

  run_grumphp_setup
  assert_success
  assert_dir_not_exists "${DDEV_APPROOT}/.git/hooks"
  assert_file_exists "${DDEV_APPROOT}/.git/something-else"
}

# Runs aljibe_extensions_setup with the given --extensions value, using a ddev
# stub that logs calls. 'ddev add-on list --installed -j' reports the add-ons
# named in INSTALLED_ADDONS (space separated), in DDEV's JSON format.
run_extensions_setup() {
  local stub_dir="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "${stub_dir}"
  export DDEV_CALLS_LOG="${BATS_TEST_TMPDIR}/ddev-calls.log"
  : > "${DDEV_CALLS_LOG}"

  local raw="" name
  for name in ${INSTALLED_ADDONS:-}; do
    raw+="${raw:+,}{\"Name\":\"${name}\",\"Repository\":\"metadrop/ddev-${name}\",\"Version\":\"v1.0.0\"}"
  done
  echo "{\"level\":\"info\",\"msg\":\"table\",\"raw\":[${raw}],\"time\":\"now\"}" > "${BATS_TEST_TMPDIR}/installed.json"

  cat > "${stub_dir}/ddev" <<'STUB'
#!/bin/bash
echo "$*" >> "${DDEV_CALLS_LOG}"
if [ "$*" = "add-on list --installed -j" ]; then
  cat "${BATS_TEST_TMPDIR}/installed.json"
fi
STUB
  chmod +x "${stub_dir}/ddev"

  # shellcheck disable=SC2016
  PATH="${stub_dir}:${PATH}" run bash -c '
    source "${INCLUDES_DIR}/create_project"
    AUTO=1
    PROVIDED_ALJIBE_EXTENSIONS="$1"
    aljibe_extensions_setup
  ' _ "$1"
}

@test "extensions NONE installs no extension" {
  run_extensions_setup NONE
  assert_success

  run grep -c "^add-on get" "${DDEV_CALLS_LOG}"
  assert_output "0"
}

@test "extensions list installs only the listed extensions" {
  run_extensions_setup "Metadrop/ddev-newman,ddev/ddev-adminer"
  assert_success
  refute_output --partial "Warning"

  run grep "^add-on get" "${DDEV_CALLS_LOG}"
  assert_output "add-on get ddev/ddev-adminer
add-on get Metadrop/ddev-newman"
}

@test "extensions list warns about unknown extensions" {
  run_extensions_setup "Metadrop/ddev-newmann,ddev/ddev-adminer"
  assert_success
  assert_output --partial "Warning: unknown extension 'Metadrop/ddev-newmann' ignored."

  run grep "^add-on get" "${DDEV_CALLS_LOG}"
  assert_output "add-on get ddev/ddev-adminer"
}

# Drives multiselect through stdin: a fake terminal reply to the cursor
# position query (row 10), then keys.
@test "multiselect returns the selection and leaves nothing behind" {
  # Space toggles option 1 (on to off), down arrow, space toggles option 2
  # (off to on), Enter accepts. Option 3 keeps its default.
  printf '\e[10;1R \e[B \n' > "${BATS_TEST_TMPDIR}/keys"

  # shellcheck disable=SC2016
  run bash -c '
    source "${INCLUDES_DIR}/create_project"
    options=(a b c)
    labels=("Option A" "Option B" "Option C")
    defaults=(true false true)
    multiselect result options labels defaults
    echo
    echo "result=${result[*]}"
    declare -F cursor_to print_options key_input >/dev/null && echo "leaked: functions"
    [ -n "$(trap -p INT)" ] && echo "leaked: trap"
    [ -n "${ESC+x}" ] && echo "leaked: ESC"
    true
  ' < "${BATS_TEST_TMPDIR}/keys"
  assert_success
  assert_line "result=false true true"
  refute_output --partial "leaked"
}

@test "deselected extensions that are installed are removed by add-on name" {
  # selenium, backstopjs and unlighthouse have repository names that the
  # 'ddev add-on list' table truncates.
  INSTALLED_ADDONS="selenium backstopjs unlighthouse mkdocs aljibe" run_extensions_setup "ddev/ddev-adminer"
  assert_success

  run grep "^add-on remove" "${DDEV_CALLS_LOG}"
  assert_output "add-on remove mkdocs
add-on remove selenium
add-on remove backstopjs
add-on remove unlighthouse"
}

@test "deselected extensions are not matched by a longer add-on name" {
  INSTALLED_ADDONS="selenium-video" run_extensions_setup NONE
  assert_success

  run grep -c "^add-on remove" "${DDEV_CALLS_LOG}"
  assert_output "0"
}

@test "Playwright add-on is installed when selected" {
  run_extensions_setup "Lullabot/ddev-playwright"
  assert_success
  refute_output --partial "Warning"

  run grep "^add-on get" "${DDEV_CALLS_LOG}"
  assert_output "add-on get Lullabot/ddev-playwright"
}

@test "Playwright add-on is preselected" {
  run_extensions_setup ""
  assert_success

  run grep -c "^add-on get Lullabot/ddev-playwright$" "${DDEV_CALLS_LOG}"
  assert_output "1"
}

@test "Playwright add-on is not installed when it is not selected" {
  run_extensions_setup "ddev/ddev-adminer"
  assert_success

  run grep -c "ddev-playwright" "${DDEV_CALLS_LOG}"
  assert_output "0"
}

@test "deselected Playwright add-on is removed by its full repository name" {
  INSTALLED_ADDONS="ddev-playwright" run_extensions_setup NONE
  assert_success

  run grep "^add-on remove" "${DDEV_CALLS_LOG}"
  assert_output "add-on remove ddev-playwright"
}

# Puts a ddev stub that logs calls first in PATH and creates an empty project.
playwright_project() {
  local stub_dir="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "${stub_dir}"
  export DDEV_CALLS_LOG="${BATS_TEST_TMPDIR}/ddev-calls.log"
  : > "${DDEV_CALLS_LOG}"
  printf '#!/bin/bash\necho "$*" >> "${DDEV_CALLS_LOG}"\n' > "${stub_dir}/ddev"
  chmod +x "${stub_dir}/ddev"
  export PATH="${stub_dir}:${PATH}"

  export DDEV_APPROOT="${BATS_TEST_TMPDIR}/project"
  mkdir -p "${DDEV_APPROOT}/.ddev/commands/host"
}

# Selects the given extensions and runs a Playwright step.
#
# $1: --extensions value.
# $2: step function.
# $3: value of AUTO (default 1).
# $4: value of TESTING_MODE (default 0).
# Standard input is the answer to the step's question.
run_playwright_step() {
  # shellcheck disable=SC2016
  run bash -c '
    set -e
    source "${INCLUDES_DIR}/create_project"
    PROVIDED_ALJIBE_EXTENSIONS="$1"
    aljibe_extensions_setup >/dev/null
    : > "${DDEV_CALLS_LOG}"
    AUTO="$3"
    TESTING_MODE="$4"
    "$2"
  ' _ "$1" "$2" "${3:-1}" "${4:-0}"
}

BROWSERS_HINT="To run the Playwright tests, install the browsers with: ddev install-playwright"
BROWSERS_QUESTION="Do you want to install the Playwright browsers now? It rebuilds the web image and restarts DDEV."

@test "playwright_setup configures Playwright when selected" {
  playwright_project
  touch "${DDEV_APPROOT}/.ddev/commands/host/configure-playwright"

  run_playwright_step Lullabot/ddev-playwright playwright_setup
  assert_success

  run cat "${DDEV_CALLS_LOG}"
  assert_output "configure-playwright"
}

@test "playwright_setup does nothing when Playwright is not selected" {
  playwright_project
  touch "${DDEV_APPROOT}/.ddev/commands/host/configure-playwright"

  run_playwright_step NONE playwright_setup
  assert_success
  assert_output ""

  run cat "${DDEV_CALLS_LOG}"
  assert_output ""
}

@test "playwright_setup skips an Aljibe without configure-playwright" {
  playwright_project

  run_playwright_step Lullabot/ddev-playwright playwright_setup
  assert_success
  assert_output --partial "has no 'ddev configure-playwright' command"

  run cat "${DDEV_CALLS_LOG}"
  assert_output ""
}

@test "the Playwright browsers are installed by default" {
  playwright_project

  run_playwright_step Lullabot/ddev-playwright suggest_playwright_browsers 0 <<< ""
  assert_success
  assert_output --partial "${BROWSERS_QUESTION}"
  assert_output --partial "[Y/n]"
  refute_output --partial "${BROWSERS_HINT}"

  run cat "${DDEV_CALLS_LOG}"
  assert_output "install-playwright"
}

@test "declining the Playwright browsers says how to install them" {
  playwright_project

  run_playwright_step Lullabot/ddev-playwright suggest_playwright_browsers 0 <<< "n"
  assert_success
  assert_output --partial "${BROWSERS_HINT}"

  run cat "${DDEV_CALLS_LOG}"
  assert_output ""
}

@test "auto and testing modes only say how to install the Playwright browsers" {
  playwright_project

  local modes
  for modes in "1 0" "0 1"; do
    # shellcheck disable=SC2086
    run_playwright_step Lullabot/ddev-playwright suggest_playwright_browsers $modes
    assert_success
    assert_output "${BROWSERS_HINT}"

    run cat "${DDEV_CALLS_LOG}"
    assert_output ""
  done
}

@test "the Playwright browsers are not suggested when Playwright is not selected" {
  playwright_project

  run_playwright_step NONE suggest_playwright_browsers 0
  assert_success
  assert_output ""

  run cat "${DDEV_CALLS_LOG}"
  assert_output ""
}

# Runs drupal_install in auto mode with a ddev stub that logs calls.
#
# Arguments are passed to parse_arguments.
run_drupal_install() {
  playwright_project

  # shellcheck disable=SC2016
  run bash -c '
    set -e
    source "${INCLUDES_DIR}/create_project"
    parse_arguments --auto "$@"
    drupal_install
  ' _ "$@"
}

@test "drupal_install sets the login form as home page on Standard" {
  run_drupal_install --profile standard
  assert_success

  run cat "${DDEV_CALLS_LOG}"
  assert_output "drush -y si standard
drush -y config:set system.site page.front /user/login
drush cr"
}

@test "drupal_install keeps the home page of other profiles" {
  local profile
  for profile in minimal demo_umami; do
    run_drupal_install --profile "$profile"
    assert_success

    run cat "${DDEV_CALLS_LOG}"
    assert_output "drush -y si ${profile}
drush cr"
  done
}

@test "drupal_install sets no home page when Drupal is not installed" {
  run_drupal_install --install --profile standard
  assert_success

  run cat "${DDEV_CALLS_LOG}"
  assert_output ""
}
