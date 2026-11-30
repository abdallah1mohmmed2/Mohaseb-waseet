const { before, after, beforeEach, test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, setDoc, updateDoc, deleteDoc, getDoc } = require('firebase/firestore');

const PROJECT_ID = 'demo-mohaseb-waseet';
const TENANT = 'tenant-test';
const USER = 'member-test';
let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: { host: '127.0.0.1', port: 8080, rules: fs.readFileSync('firestore.rules', 'utf8') },
  });
});

after(async () => env.cleanup());

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'users', USER), { tenantId: TENANT, active: true });
    await setDoc(doc(db, 'tenants', TENANT, 'members', USER), { active: true });
  });
});

function memberDb() {
  return env.authenticatedContext(USER, { email: 'member@example.test', email_verified: true }).firestore();
}

test('entity create requires revision 1 and operationId', async () => {
  const db = memberDb();
  const ref = doc(db, 'tenants', TENANT, 'sales', 'sale-1');
  await assertSucceeds(setDoc(ref, { amount: 100, revision: 1, _sync: { operationId: 'op-1' } }));
  await assertFails(setDoc(doc(db, 'tenants', TENANT, 'sales', 'sale-2'), { amount: 50, revision: 0, _sync: { operationId: 'op-2' } }));
  await assertFails(setDoc(doc(db, 'tenants', TENANT, 'sales', 'sale-3'), { amount: 50, revision: 1 }));
});

test('update must advance revision by exactly one; stale and jump writes are rejected', async () => {
  const db = memberDb();
  const ref = doc(db, 'tenants', TENANT, 'sales', 'sale-1');
  await env.withSecurityRulesDisabled(async (ctx) => setDoc(doc(ctx.firestore(), 'tenants', TENANT, 'sales', 'sale-1'), {
    amount: 100, revision: 3, _sync: { operationId: 'seed' },
  }));
  await assertSucceeds(updateDoc(ref, { amount: 120, revision: 4, _sync: { operationId: 'op-4' } }));
  await assertFails(updateDoc(ref, { amount: 130, revision: 4, _sync: { operationId: 'stale' } }));
  await assertFails(updateDoc(ref, { amount: 140, revision: 6, _sync: { operationId: 'jump' } }));
});

test('legacy document without revision cannot be updated by client', async () => {
  const db = memberDb();
  const ref = doc(db, 'tenants', TENANT, 'sales', 'legacy-sale');
  await env.withSecurityRulesDisabled(async (ctx) => setDoc(doc(ctx.firestore(), 'tenants', TENANT, 'sales', 'legacy-sale'), { amount: 25 }));
  await assertFails(updateDoc(ref, { amount: 30, revision: 1, _sync: { operationId: 'legacy-update' } }));
});

test('physical deletion of synchronized accounting documents is blocked', async () => {
  const db = memberDb();
  const ref = doc(db, 'tenants', TENANT, 'sales', 'sale-1');
  await assertSucceeds(setDoc(ref, { amount: 1, revision: 1, _sync: { operationId: 'create' } }));
  await assertFails(deleteDoc(ref));
});

test('settings manifest generation must start at one and increment monotonically', async () => {
  const db = memberDb();
  const ref = doc(db, 'tenants', TENANT, 'settings', 'settings_manifest');
  await assertSucceeds(setDoc(ref, { generation: 1, revision: '1' }));
  await assertSucceeds(updateDoc(ref, { generation: 2, revision: '2' }));
  await assertFails(updateDoc(ref, { generation: 2, revision: 'stale-2' }));
  await assertFails(updateDoc(ref, { generation: 4, revision: 'jump-4' }));
});

test('settings manifest rejects invalid initial generation', async () => {
  const db = memberDb();
  const ref = doc(db, 'tenants', TENANT, 'settings', 'settings_manifest');
  await assertFails(setDoc(ref, { generation: 3, revision: '3' }));
});
