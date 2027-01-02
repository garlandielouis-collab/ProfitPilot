import test from 'node:test';
import assert from 'node:assert/strict';

import { isPublicAppPath } from '../lib/publicRoutes';

test('isPublicAppPath — routes publiques et vitrines', () => {
  assert.equal(isPublicAppPath('/'), true);
  assert.equal(isPublicAppPath('/pricing'), true);
  assert.equal(isPublicAppPath('/auth/login'), true);
  assert.equal(isPublicAppPath('/onboarding'), true);
  assert.equal(isPublicAppPath('/store/demo'), true);
  assert.equal(isPublicAppPath('/apercu/demo'), true);
});

test('isPublicAppPath — routes applicatives protégées', () => {
  assert.equal(isPublicAppPath('/dashboard'), false);
  assert.equal(isPublicAppPath('/sales'), false);
  assert.equal(isPublicAppPath('/settings'), false);
  assert.equal(isPublicAppPath('/products'), false);
  assert.equal(isPublicAppPath('/creances'), false);
  assert.equal(isPublicAppPath('/expenses'), false);
});

test('isPublicAppPath — pages visiteur du parcours conversion accessibles sans session', () => {
  // Le proxy utilisait sa propre liste réduite et redirigeait ces pages vers
  // /auth/login. Ce test verrouille la source unique utilisée par proxy.ts.
  for (const path of [
    '/pricing',
    '/faq',
    '/guide',
    '/blog',
    '/updates',
    '/legal/mentions-legales',
    '/legal/privacy',
    '/checkout',
    '/auth/forgot-password',
    '/auth/reset-password',
    '/auth/accept-invitation',
  ]) {
    assert.equal(isPublicAppPath(path), true, `${path} doit être public`);
  }
});
