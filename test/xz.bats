#!/usr/bin/env bats

load test_helper
export RUBY_BUILD_SKIP_MIRROR=1
export RUBY_BUILD_CACHE_PATH="$TMP/cache"

GZ="http://example.com/packages/package-1.0.0.tar.gz#ba988b1bb4250dee0b9dd3d4d722f9c64b2bacfc805d1b6eba7426bda72dd3c5"
XZ="http://example.com/packages/package-1.0.0.tar.xz#5dbb8443a4b29a84a25063261e4d294a0895f0294a9e49953d36f66711712b96"

setup() {
  mkdir -p "$RUBY_BUILD_CACHE_PATH"
}

# Stand in for `tar` on a system that either can or cannot read xz archives.
# Extraction is always done by the real gzip-only `tar`, since the machine
# running the tests might lack xz support.
stub_tar() {
  local xz_supported="$1" extract_flags="$2"
  stub tar "tJf - : cat >/dev/null; $xz_supported" \
    "$extract_flags package-1.0.0.tar.* : $(type -p tar) xzf $FIXTURE_ROOT/package-1.0.0.tar.gz"
}

stub_download() {
  stub curl "-q -fL -o * $1 : cp $FIXTURE_ROOT/\${5##*/} \$4"
}

install_with_xz() {
  run_inline_definition <<DEF
install_package "package-1.0.0" "$GZ" --xz "$XZ" copy
DEF
}

@test "xz tarball is preferred over gz" {
  stub_tar true xJf
  stub_download "http://example.com/packages/package-1.0.0.tar.xz"

  install_with_xz

  assert_success
  assert_output_contains "Downloading package-1.0.0.tar.xz..."
  assert [ -x "${INSTALL_ROOT}/bin/package" ]
  assert [ -e "${RUBY_BUILD_CACHE_PATH}/package-1.0.0.tar.xz" ]

  unstub curl
  unstub tar
}

@test "falls back to gz if tar does not support xz" {
  stub_tar false xzf
  stub_download "http://example.com/packages/package-1.0.0.tar.gz"

  install_with_xz

  assert_success
  assert_output_contains "Downloading package-1.0.0.tar.gz..."
  assert [ -x "${INSTALL_ROOT}/bin/package" ]
  assert [ -e "${RUBY_BUILD_CACHE_PATH}/package-1.0.0.tar.gz" ]

  unstub curl
  unstub tar
}

@test "cached gz tarball is reused instead of downloading xz" {
  stub_tar true xzf
  stub curl
  cp "${FIXTURE_ROOT}/package-1.0.0.tar.gz" "$RUBY_BUILD_CACHE_PATH"

  install_with_xz

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]
  refute [ -e "${RUBY_BUILD_CACHE_PATH}/package-1.0.0.tar.xz" ]

  unstub curl
  unstub tar
}

@test "gz tarball in build location is reused instead of downloading xz" {
  export RUBY_BUILD_CACHE_PATH=
  export RUBY_BUILD_BUILD_PATH="${TMP}/build"
  stub_tar true xzf
  stub curl
  mkdir -p "$RUBY_BUILD_BUILD_PATH"
  cp "${FIXTURE_ROOT}/package-1.0.0.tar.gz" "$RUBY_BUILD_BUILD_PATH"

  install_with_xz

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub tar
}

@test "cached xz tarball is preferred over cached gz" {
  stub_tar true xJf
  stub curl
  cp "${FIXTURE_ROOT}"/package-1.0.0.tar.{gz,xz} "$RUBY_BUILD_CACHE_PATH"

  install_with_xz

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub tar
}

@test "cached gz tarball with invalid checksum is ignored and xz is downloaded" {
  stub_tar true xJf
  stub_download "http://example.com/packages/package-1.0.0.tar.xz"
  echo invalid > "${RUBY_BUILD_CACHE_PATH}/package-1.0.0.tar.gz"

  install_with_xz

  assert_success
  assert_output_contains "checksum mismatch"
  assert [ -x "${INSTALL_ROOT}/bin/package" ]
  assert [ -e "${RUBY_BUILD_CACHE_PATH}/package-1.0.0.tar.xz" ]

  unstub curl
  unstub tar
}

@test "gz is used without checking for xz support if definition has no xz link" {
  stub tar "xzf package-1.0.0.tar.gz : $(type -p tar) xzf package-1.0.0.tar.gz"
  stub_download "http://example.com/packages/package-1.0.0.tar.gz"

  install_fixture definitions/with-checksum

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub tar
}

@test "xz tarball with invalid checksum is rejected" {
  stub tar "tJf - : cat >/dev/null"
  stub_download "http://example.com/packages/package-1.0.0.tar.xz"

  XZ="${XZ%#*}#${GZ#*#}"
  install_with_xz

  assert_failure
  assert_output_contains "checksum mismatch: package-1.0.0.tar.xz"
  refute [ -e "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub tar
}

@test "xz link can be combined with a condition" {
  stub tar
  stub curl

  run_inline_definition <<DEF
never() { return 1; }
install_package "package-1.0.0" "$GZ" --xz "$XZ" copy --if never
DEF

  assert_success
  refute [ -e "${INSTALL_ROOT}/bin/package" ]

  unstub curl
  unstub tar
}

@test "gz is used if complete mirror URL is not for an xz file" {
  export RUBY_BUILD_SKIP_MIRROR=
  export RUBY_BUILD_MIRROR_PACKAGE_URL="http://mirror.example.com/package-1.0.0.tar.gz"
  stub curl "-*I* $RUBY_BUILD_MIRROR_PACKAGE_URL : true" \
    "-q -fL -o * $RUBY_BUILD_MIRROR_PACKAGE_URL : cp $FIXTURE_ROOT/package-1.0.0.tar.gz \$4"

  install_with_xz

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
}

@test "tarball override takes precedence over xz link" {
  export RUBY_BUILD_TARBALL_OVERRIDE="http://example.com/custom/package-1.0.0.tar.gz"
  stub_download "http://example.com/custom/package-1.0.0.tar.gz"

  run_inline_definition <<DEF
install_package "ruby-1.0.0" "$GZ" --xz "$XZ" copy
DEF

  assert_success
  assert [ -x "${INSTALL_ROOT}/bin/package" ]

  unstub curl
}
