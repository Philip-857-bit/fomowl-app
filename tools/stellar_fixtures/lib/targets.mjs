// Fixture output directories, relative to the workspace root that holds both repositories.
const MOBILE_ROOT = 'fomowl_wallet/test/fixtures/stellar/acceptance';
const BACKEND_ROOT = 'backend/tests/fixtures/stellar/acceptance';

/** Mobile-only fixture directory. */
export function mobile(section) {
  return [`${MOBILE_ROOT}/${section}`];
}

/** Fixture directory copied byte-for-byte into both repositories. */
export function shared(section) {
  return [`${MOBILE_ROOT}/${section}`, `${BACKEND_ROOT}/${section}`];
}

/** Backend-only fixture directory. */
export function backend(section) {
  return [`${BACKEND_ROOT}/${section}`];
}

export const CONTRACT_FIXTURE_DIR = `${MOBILE_ROOT}/contract`;
export const CONTRACT_PACKAGE_DIR = 'backend/docs/contracts/stellar/v1';
