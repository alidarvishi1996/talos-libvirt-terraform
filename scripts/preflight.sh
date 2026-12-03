#!/usr/bin/env bash
set -Eeuo pipefail

errors=0

check_command() {
  local command_name="$1"
  if command -v "$command_name" >/dev/null 2>&1; then
    printf 'OK   %s: %s\n' "$command_name" "$(command -v "$command_name")"
  else
    printf 'FAIL %s is not installed\n' "$command_name"
    errors=$((errors + 1))
  fi
}

check_command terraform
check_command virsh
check_command kubectl
check_command curl
check_command python3

if grep -qm1 -E '(^| )(vmx|svm)( |$)' /proc/cpuinfo; then
  printf 'OK   CPU virtualization flag found\n'
else
  printf 'FAIL CPU virtualization flag (vmx/svm) is not visible\n'
  errors=$((errors + 1))
fi

if [[ -c /dev/kvm && -r /dev/kvm && -w /dev/kvm ]]; then
  printf 'OK   /dev/kvm is readable and writable\n'
else
  printf 'FAIL /dev/kvm is unavailable or not accessible to this user\n'
  errors=$((errors + 1))
fi

if virsh -c qemu:///system uri >/dev/null 2>&1; then
  printf 'OK   libvirt system connection is available\n'
else
  printf 'FAIL cannot connect to qemu:///system as the current user\n'
  errors=$((errors + 1))
fi

if (( errors > 0 )); then
  printf '\nPreflight failed with %d issue(s). See README.md for Ubuntu setup.\n' "$errors" >&2
  exit 1
fi

printf '\nPreflight passed.\n'
