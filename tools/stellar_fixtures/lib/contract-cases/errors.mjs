// Conformance cases for gateway error bodies and the exact legacy middleware bodies (B18).
import { ROLES } from '../keys.mjs';
import { conforms, gatewayError, violates, WALLET } from './common.mjs';

const request = () => ({ walletAddress: WALLET, accountId: ROLES.source().publicKey() });
const op = 'postAccount';

function gatewayErrors() {
  return [
    conforms('error_400_unknown_field', op, 400, { request: request(), body: gatewayError('STELLAR_UNKNOWN_FIELD', 'Request contains an undeclared field.') }),
    conforms('error_400_secret_material', op, 400, { request: request(), body: gatewayError('STELLAR_SECRET_MATERIAL_REJECTED', 'Secret material is never accepted.') }),
    conforms('error_400_invalid_address', op, 400, { request: request(), body: gatewayError('STELLAR_INVALID_ADDRESS', 'Invalid Stellar address.') }),
    conforms('error_401', op, 401, { request: request(), body: gatewayError('STELLAR_UNAUTHORIZED', 'Wallet session required.') }),
    conforms('error_403', op, 403, { request: request(), body: gatewayError('STELLAR_FORBIDDEN', 'Wallet session does not match walletAddress.') }),
    conforms('error_404_network', op, 404, { networkKey: 'stellar:mainnet', request: request(), body: gatewayError('STELLAR_NETWORK_UNSUPPORTED', 'Unknown Stellar network.') }),
    conforms('error_413', op, 413, { request: request(), body: gatewayError('STELLAR_PAYLOAD_TOO_LARGE', 'Request too large.') }),
    conforms('error_429_gateway', op, 429, {
      request: request(), headers: { 'Retry-After': '5' }, body: gatewayError('STELLAR_RATE_LIMITED', 'Too many Stellar requests.', 5),
      clientInterpretation: 'wait_retry_after_then_back_off',
    }),
    conforms('error_503_disabled', op, 503, { request: request(), body: gatewayError('STELLAR_DISABLED', 'Stellar is not enabled.') }),
    conforms('error_503_emergency_shutdown', op, 503, { request: request(), body: gatewayError('STELLAR_EMERGENCY_SHUTDOWN', 'Stellar is temporarily stopped.') }),
    conforms('error_503_network_unavailable', op, 503, { request: request(), body: gatewayError('STELLAR_NETWORK_UNAVAILABLE', 'Stellar network unavailable.') }),
    conforms('error_503_provider_retry_hint', op, 503, {
      request: request(), headers: { 'Retry-After': '3' }, body: gatewayError('STELLAR_PROVIDER_UNAVAILABLE', 'Stellar provider temporarily unavailable.', 3),
    }),
    conforms('error_504', op, 504, { request: request(), body: gatewayError('STELLAR_PROVIDER_TIMEOUT', 'Stellar provider timed out.') }),
    violates('error_429_missing_retry_after_header', op, 429, 'header', { request: request(), body: gatewayError('STELLAR_RATE_LIMITED', 'Too many Stellar requests.', 5) }),
    violates('error_429_header_disagrees_with_body', op, 429, 'semantic', {
      request: request(), headers: { 'Retry-After': '9' }, body: gatewayError('STELLAR_RATE_LIMITED', 'Too many Stellar requests.', 5),
    }),
    violates('error_429_missing_retry_after_seconds', op, 429, 'schema', { request: request(), headers: { 'Retry-After': '5' }, body: gatewayError('STELLAR_RATE_LIMITED', 'Too many Stellar requests.') }),
    violates('error_429_zero_retry_after', op, 429, 'header', { request: request(), headers: { 'Retry-After': '0' }, body: gatewayError('STELLAR_RATE_LIMITED', 'Too many Stellar requests.', 1) }),
    violates('error_400_with_503_code', op, 400, 'schema', { request: request(), body: gatewayError('STELLAR_PROVIDER_UNAVAILABLE', 'Unavailable.') }),
    violates('error_503_unknown_code', op, 503, 'schema', { request: request(), body: gatewayError('STELLAR_SOMETHING_ELSE', 'Unknown.') }),
    violates('error_without_schema_version', op, 503, 'schema', { request: request(), body: { error: { code: 'STELLAR_PROVIDER_UNAVAILABLE', message: 'Unavailable.' } } }),
    violates('error_401_undeclared_on_public_read', 'getCapabilities', 401, 'schema', { body: gatewayError('STELLAR_UNAUTHORIZED', 'Not used on public reads.') }),
  ];
}

function legacyMiddleware() {
  const governor = { error: 'Rate limit exceeded', message: 'Please retry in 1 second.' };
  const feature = { error: 'Feature unavailable', code: 'FEATURE_DISABLED', feature: 'transfers', message: 'This feature is temporarily unavailable.' };
  const maintenance = { error: 'Maintenance', code: 'MAINTENANCE_MODE', message: 'Owllet is temporarily undergoing maintenance. Please try again shortly.', retryAfterSeconds: 300 };
  const submitRequest = { walletAddress: WALLET, intentId: '6f1f6c1e-3a52-4c55-9a7e-2b8f1d0c9e41', expectedTransactionHash: '00'.repeat(32), envelopeXdr: 'AAAA' };
  return [
    conforms('legacy_governor_429', op, 429, {
      request: request(), headers: { 'Retry-After': '1' }, body: governor, clientInterpretation: 'treat_as_rate_limited_honor_retry_after',
    }),
    conforms('legacy_governor_429_plural', op, 429, { request: request(), headers: { 'Retry-After': '3' }, body: { ...governor, message: 'Please retry in 3 seconds.' } }),
    conforms('legacy_feature_disabled_503', 'postSubmit', 503, {
      request: submitRequest, body: feature, clientInterpretation: 'block_submission_keep_read_only_reconciliation',
    }),
    conforms('legacy_maintenance_503', 'postSubmit', 503, {
      request: submitRequest, headers: { 'Retry-After': '300' }, body: maintenance, clientInterpretation: 'show_maintenance_honor_retry_after',
    }),
    conforms('legacy_maintenance_503_zero_retry', op, 503, {
      request: request(), headers: { 'Retry-After': '0' }, body: { ...maintenance, retryAfterSeconds: 0 }, clientInterpretation: 'use_client_minimum_backoff',
    }),
    violates('legacy_governor_with_extra_field', op, 429, 'schema', { request: request(), headers: { 'Retry-After': '1' }, body: { ...governor, code: 'RATE_LIMITED' } }),
    violates('legacy_governor_header_disagrees', op, 429, 'semantic', { request: request(), headers: { 'Retry-After': '2' }, body: governor }),
    violates('legacy_maintenance_header_disagrees', op, 503, 'semantic', { request: request(), headers: { 'Retry-After': '60' }, body: maintenance }),
    violates('legacy_feature_disabled_with_retry_after', op, 503, 'semantic', { request: request(), headers: { 'Retry-After': '30' }, body: feature }),
    violates('legacy_maintenance_missing_retry_after_seconds', op, 503, 'schema', { request: request(), body: { ...maintenance, retryAfterSeconds: undefined } }),
  ];
}

export function errorCases() {
  return [...gatewayErrors(), ...legacyMiddleware()];
}
