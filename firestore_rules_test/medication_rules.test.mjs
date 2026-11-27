// Real Firestore rules evaluation, using only Node's built-in modules.
// Run sequentially with the existing rule suites in a disposable demo namespace.
import { test, beforeEach } from 'node:test';
import assert from 'node:assert/strict';

const PROJECT = process.env.GCLOUD_PROJECT || 'demo-medfollow';
const HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
const BASE = 'http://' + HOST + '/v1/projects/' + PROJECT + '/databases/(default)/documents';
const ADMIN = { Authorization: 'Bearer owner' };
function auth(uid) {
  if (!uid) return {};
  const enc = value => Buffer.from(JSON.stringify(value)).toString('base64url');
  const now = Math.floor(Date.now() / 1000);
  const token = enc({alg: 'none', typ: 'JWT'}) + '.' + enc({
    iss: 'https://securetoken.google.com/' + PROJECT, aud: PROJECT,
    sub: uid, user_id: uid, iat: now, exp: now + 3600, auth_time: now,
    email: uid + '@example.com',
    firebase: {sign_in_provider: 'password', identities: {}},
  }) + '.';
  return { Authorization: 'Bearer ' + token };
}
function value(v) {
  if (v === null) return {nullValue: null};
  if (typeof v === 'boolean') return {booleanValue: v};
  if (typeof v === 'string') return {stringValue: v};
  if (typeof v === 'number') return Number.isInteger(v)
    ? {integerValue: String(v)} : {doubleValue: v};
  if (Array.isArray(v)) return {arrayValue: {values: v.map(value)}};
  if (v instanceof Date) return {timestampValue: v.toISOString()};
  return {mapValue: {fields: fields(v)}};
}
const fields = data => Object.fromEntries(Object.entries(data).map(([k,v]) => [k, value(v)]));
async function request(method, suffix, headers, body) {
  return fetch(BASE + suffix, {
    method, headers: {'Content-Type': 'application/json', ...headers},
    body: body === undefined ? undefined : JSON.stringify(body),
  });
}
const write = (path, uid, data) => request('PATCH', '/' + path, uid === 'ADMIN' ? ADMIN : auth(uid), {fields: fields(data)});
const read = (path, uid) => request('GET', '/' + path, uid === 'ADMIN' ? ADMIN : auth(uid));
const profile = (role = 'patient') => ({displayName: 'Fictional user', email: 'fixture@example.com', role, linkedDoctorIds: []});
const medication = (overrides = {}) => ({
  patientId: 'alice', name: 'Fictional vitamin', doseAmount: 500, doseUnit: 'mg',
  scheduledTimes: ['08:00', '20:00'], stockAmount: 8, refillThreshold: 7,
  isActive: true, stockUnit: 'tablet', unitsPerDose: 1, revision: 1,
  createdAt: CREATED_AT, scheduleChangedAt: CREATED_AT, ...overrides,
});
// FIX-02: device-clock creation time (a Firestore timestamp). FIX-03: the
// first schedule takes effect at creation (scheduleChangedAt == createdAt).
const CREATED_AT = new Date('2026-11-13T12:10:00Z');
// A legacy (pre-FIX-02) document: no createdAt/scheduleChangedAt at all.
const legacy = (overrides = {}) => {
  const {createdAt, scheduleChangedAt, ...rest} = medication(overrides);
  return rest;
};
async function query(uid, patientId) {
  const filters = patientId === undefined ? {} : {where: {fieldFilter: {
    field: {fieldPath: 'patientId'}, op: 'EQUAL', value: {stringValue: patientId},
  }}};
  return request('POST', ':runQuery', auth(uid), {structuredQuery: {
    from: [{collectionId: 'medications'}], ...filters,
  }});
}
beforeEach(async () => {
  const reset = await fetch('http://' + HOST + '/emulator/v1/projects/' + PROJECT + '/databases/(default)/documents',
    {method: 'DELETE'});
  assert.equal(reset.status, 200);
  for (const [uid, role] of [['alice','patient'], ['bob','patient'], ['doctor','doctor'], ['unlinked','doctor']]) {
    assert.equal((await write('users/' + uid, 'ADMIN', profile(role))).status, 200);
  }
});

test('medications: own CRUD, revision conflict, soft delete and retained history', async () => {
  const original = medication();
  assert.equal((await read('medications/new-random-id', 'alice')).status, 404); // creation transaction
  assert.equal((await write('medications/m1', 'alice', original)).status, 200);
  assert.equal((await read('medications/m1', 'alice')).status, 200);
  assert.equal((await write('doseRecords/history-1', 'ADMIN', {patientId: 'alice', medicationId: 'm1', status: 'taken'})).status, 200);
  const edited = medication({name: 'Updated fictional vitamin', revision: 2});
  assert.equal((await write('medications/m1', 'alice', edited)).status, 200);
  assert.equal((await write('medications/m1', 'alice', edited)).status, 403);
  const inactive = {...edited, isActive: false, revision: 3};
  assert.equal((await write('medications/m1', 'alice', inactive)).status, 200);
  assert.equal((await read('medications/m1', 'alice')).status, 200);
  assert.equal((await write('medications/m1', 'alice', {...inactive, isActive: true, revision: 4})).status, 403);
  assert.equal((await request('DELETE', '/medications/m1', auth('alice'))).status, 403);
  const history = await (await read('doseRecords/history-1', 'ADMIN')).json();
  assert.equal(history.fields.status.stringValue, 'taken');
});

test('medications: anonymous, other patient and doctor writes are denied', async () => {
  assert.equal((await write('medications/m1', 'alice', medication())).status, 200);
  for (const uid of [null, 'bob', 'doctor', 'unlinked']) {
    assert.equal((await write('medications/m1', uid, medication({stockAmount: 0, revision: 2}))).status, 403);
    assert.equal((await read('medications/m1', uid)).status, 403);
  }
  assert.equal((await write('medications/m2', 'alice', medication({patientId: 'bob'}))).status, 403);
  assert.equal((await write('medications/m1', 'alice', medication({patientId: 'bob', revision: 2}))).status, 403);
});

test('medications: queries require patient scope and linked doctors are read-only', async () => {
  await write('medications/m1', 'alice', medication());
  await write('medications/m2', 'bob', medication({patientId: 'bob'}));
  assert.equal((await query('alice', 'alice')).status, 200);
  assert.equal((await query('alice', 'bob')).status, 403);
  assert.equal((await query('alice')).status, 403);
  await write('doctorLinks/alice_doctor', 'ADMIN', {patientId: 'alice', doctorId: 'doctor', status: 'active'});
  assert.equal((await read('medications/m1', 'doctor')).status, 200);
  assert.equal((await query('doctor', 'alice')).status, 200);
  assert.equal((await query('doctor')).status, 403);
  assert.equal((await query('unlinked', 'alice')).status, 403);
  assert.equal((await write('medications/m1', 'doctor', medication({revision: 2}))).status, 403);
  await write('doctorLinks/alice_doctor', 'ADMIN', {patientId: 'alice', doctorId: 'doctor', status: 'revoked'});
  assert.equal((await read('medications/m1', 'doctor')).status, 403);
  assert.equal((await query('doctor', 'alice')).status, 403);
});

test('medications: validates all fields and all daily time positions on the server', async () => {
  const invalid = [
    {name: ''}, {name: '  '}, {name: ' untrimmed'}, {name: 'x'.repeat(101)},
    {doseAmount: 0}, {doseAmount: -1}, {doseAmount: 1000000001},
    {doseUnit: 'invalid'}, {stockUnit: 'invalid'},
    {stockAmount: -1}, {stockAmount: 1.5}, {refillThreshold: -1},
    {unitsPerDose: 0}, {unitsPerDose: 0.5}, {scheduledTimes: []},
    {scheduledTimes: ['08:00', '08:00']}, {scheduledTimes: ['08:00', '24:00']},
    {scheduledTimes: ['08:00', 9]}, {revision: 2}, {extraField: 'unexpected'},
  ];
  for (const [i, changes] of invalid.entries()) {
    assert.equal((await write('medications/bad-' + i, 'alice', medication(changes))).status, 403, JSON.stringify(changes));
  }
  const times = Array.from({length: 24}, (_, i) => String(i).padStart(2, '0') + ':00');
  assert.equal((await write('medications/maximum', 'alice', medication({scheduledTimes: times}))).status, 200);
  const badLast = [...times]; badLast[23] = '25:00';
  assert.equal((await write('medications/bad-last', 'alice', medication({scheduledTimes: badLast}))).status, 403);
  assert.equal((await write('medications/too-many', 'alice', medication({scheduledTimes: [...times, '00:01']}))).status, 403);
  assert.equal((await write('medications/zero', 'alice', medication({stockAmount: 0, unitsPerDose: null}))).status, 200);
});

test('medications: createdAt is required on create and immutable (FIX-02)', async () => {
  // Create: required, and must be a timestamp.
  assert.equal((await write('medications/no-created', 'alice', legacy())).status, 403);
  assert.equal((await write('medications/string-created', 'alice',
    medication({createdAt: '2026-11-13T12:10:00Z'}))).status, 403);
  assert.equal((await write('medications/null-created', 'alice',
    medication({createdAt: null}))).status, 403);
  assert.equal((await write('medications/m1', 'alice', medication())).status, 200);
  // Update: same createdAt is allowed (edits, supply changes, delete).
  assert.equal((await write('medications/m1', 'alice',
    medication({name: 'Edited fictional vitamin', revision: 2}))).status, 200);
  // Changing or removing it is denied.
  assert.equal((await write('medications/m1', 'alice',
    medication({revision: 3, createdAt: new Date('2026-11-01T00:00:00Z')}))).status, 403);
  assert.equal((await write('medications/m1', 'alice', legacy({revision: 3}))).status, 403);
  const stored = await (await read('medications/m1', 'alice')).json();
  assert.equal(stored.fields.createdAt.timestampValue, '2026-11-13T12:10:00Z');
});

test('medications: legacy documents without createdAt stay editable (FIX-02)', async () => {
  // Written by an older app version (seeded as admin, bypassing rules).
  assert.equal((await write('medications/old', 'ADMIN', legacy())).status, 200);
  assert.equal((await write('medications/old', 'alice',
    legacy({name: 'Edited legacy vitamin', revision: 2}))).status, 200);
  // A legacy document cannot gain a createdAt later (immutability).
  assert.equal((await write('medications/old', 'alice', medication({revision: 3}))).status, 403);
  assert.equal((await write('medications/old', 'alice',
    legacy({isActive: false, revision: 3}))).status, 200);
});

const docName = path =>'projects/' + PROJECT + '/databases/(default)/documents/' + path;
test('medications: scheduleChangedAt only moves with scheduledTimes (FIX-03)', async () => {
  // Create: required and equal to createdAt.
  const {scheduleChangedAt, ...missing} = medication();
  assert.equal((await write('medications/no-schedule', 'alice', missing)).status, 403);
  assert.equal((await write('medications/other-schedule', 'alice',
    medication({scheduleChangedAt: new Date('2026-11-01T00:00:00Z')}))).status, 403);
  assert.equal((await write('medications/m1', 'alice', medication())).status, 200);
  // Same times: it cannot change or be removed on its own.
  assert.equal((await write('medications/m1', 'alice',
    medication({revision: 2, scheduleChangedAt: new Date()}))).status, 403);
  const {scheduleChangedAt: _, ...removed} = medication({revision: 2});
  assert.equal((await write('medications/m1', 'alice', removed)).status, 403);
  assert.equal((await write('medications/m1', 'alice',
    medication({name: 'Renamed fictional vitamin', revision: 2}))).status, 200);
  // New times: it must move to "now" (device clock within 10 minutes).
  const times = ['09:00', '21:00'];
  assert.equal((await write('medications/m1', 'alice',
    medication({scheduledTimes: times, revision: 3}))).status, 403); // unchanged
  assert.equal((await write('medications/m1', 'alice', medication({scheduledTimes: times,
    revision: 3, scheduleChangedAt: new Date(Date.now() - 24 * 3600 * 1000)}))).status, 403); // backdated
  // FIX-08: the new times carry their own start (= scheduleChangedAt).
  const now = new Date();
  assert.equal((await write('medications/m1', 'alice', medication({scheduledTimes: times,
    revision: 3, scheduleChangedAt: now,
    timeAddedAt: {'09:00': now, '21:00': now}}))).status, 200);
});

test('medications: an older document gains scheduleChangedAt only with new times (FIX-03)', async () => {
  assert.equal((await write('medications/old', 'ADMIN', legacy())).status, 200);
  const {createdAt, ...withoutCreated} = medication({revision: 2, scheduleChangedAt: new Date()});
  // Same times: cannot add one (that would invent a known schedule start).
  assert.equal((await write('medications/old', 'alice', withoutCreated)).status, 403);
  assert.equal((await write('medications/old', 'alice', legacy({revision: 2}))).status, 200);
  const now = new Date();
  const {createdAt: __, ...newTimes} = medication({revision: 3,
    scheduledTimes: ['10:00'], scheduleChangedAt: now, timeAddedAt: {'10:00': now}});
  assert.equal((await write('medications/old', 'alice', newTimes)).status, 200);
});

async function consume(receiptId, stock, revision, uid = 'alice', includeStock = true) {
  const writes = [];
  if (includeStock) writes.push({
    update: {name: docName('medications/m1'), fields: fields(medication({stockAmount: stock, revision}))},
    currentDocument: {exists: true},
  });
  writes.push({
    update: {name: docName('medications/m1/consumptions/' + receiptId),
      fields: fields({patientId: 'alice', doseRecordId: receiptId, units: 1, revision})},
    currentDocument: {exists: false},
    updateTransforms: [{fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'}],
  });
  return request('POST', ':commit', auth(uid), {writes});
}

test('consumption: atomic receipt/deduction, immutable receipt and restart read', async () => {
  await write('medications/m1', 'alice', medication());
  assert.equal((await read('medications/m1/consumptions/dose-1', 'alice')).status, 404);
  assert.equal((await consume('dose-1', 7, 2)).status, 200);
  const receipt = await read('medications/m1/consumptions/dose-1', 'alice');
  assert.equal(receipt.status, 200);
  assert.equal((await consume('dose-1', 6, 3)).status >= 400, true);
  assert.equal((await request('DELETE', '/medications/m1/consumptions/dose-1', auth('alice'))).status, 403);
  const freshRead = await (await read('medications/m1', 'alice')).json();
  assert.equal(Number(freshRead.fields.stockAmount.integerValue), 7);
  assert.equal((await read('medications/m1/consumptions/dose-1', 'bob')).status, 403);
});

test('consumption: no standalone/fake receipt, wrong delta, overdraft or cross-patient deduction', async () => {
  await write('medications/m1', 'alice', medication({stockAmount: 1}));
  assert.equal((await consume('alone', 1, 1, 'alice', false)).status, 403);
  assert.equal((await consume('wrong-delta', 1, 2)).status, 403);
  assert.equal((await consume('cross', 0, 2, 'bob')).status, 403);
  assert.equal((await consume('valid', 0, 2)).status, 200);
  assert.equal((await consume('overdraft', -1, 3)).status, 403);
  const finalRead = await (await read('medications/m1', 'alice')).json();
  assert.equal(Number(finalRead.fields.stockAmount.integerValue), 0);
});

// FIX-08: per-time start moments for times ADDED by an edit.
const added = (overrides = {}) => {
  const now = new Date();
  return medication({scheduledTimes: ['08:00', '12:00', '20:00'], revision: 2,
    scheduleChangedAt: now, timeAddedAt: {'12:00': now}, ...overrides});
};

test('timeAddedAt: created empty; a new time carries exactly scheduleChangedAt (FIX-08)', async () => {
  assert.equal((await write('medications/bad-create', 'alice',
    medication({timeAddedAt: {'08:00': CREATED_AT}}))).status, 403, 'entries at creation');
  assert.equal((await write('medications/m1', 'alice', medication({timeAddedAt: {}}))).status, 200);
  // Valid: 12:00 added, its entry equals the new scheduleChangedAt.
  assert.equal((await write('medications/m1', 'alice', added())).status, 200);
});

test('timeAddedAt: backdated, missing, extra or malformed entries are denied (FIX-08)', async () => {
  assert.equal((await write('medications/m1', 'alice', medication())).status, 200);
  const now = new Date();
  const yesterday = new Date(Date.now() - 24 * 3600 * 1000);
  const denied = {
    'backdated value': added({scheduleChangedAt: now, timeAddedAt: {'12:00': yesterday}}),
    'value differs from scheduleChangedAt': added({scheduleChangedAt: now,
      timeAddedAt: {'12:00': new Date(now.getTime() - 60 * 1000)}}),
    'no entry for the new time': added({timeAddedAt: {}}),
    'entry for an unchanged time': added({timeAddedAt: {'12:00': now, '08:00': now}}),
    'key not in scheduledTimes': added({timeAddedAt: {'12:00': now, '13:00': now}}),
    'non-timestamp value': added({timeAddedAt: {'12:00': '2026-11-27T12:00:00Z'}}),
    'not a map': added({timeAddedAt: ['12:00']}),
    'backdated scheduleChangedAt too': added({scheduleChangedAt: yesterday,
      timeAddedAt: {'12:00': yesterday}}),
  };
  for (const [reason, doc] of Object.entries(denied)) {
    assert.equal((await write('medications/m1', 'alice', doc)).status, 403, reason);
  }
});

test('timeAddedAt: kept entries never change; removed times drop theirs (FIX-08)', async () => {
  assert.equal((await write('medications/m1', 'alice', medication())).status, 200);
  const first = added();
  assert.equal((await write('medications/m1', 'alice', first)).status, 200);
  const at12 = first.timeAddedAt['12:00'];
  // Same times (name/dose/stock edit): the map cannot change or vanish.
  assert.equal((await write('medications/m1', 'alice',
    {...first, revision: 3, name: 'Renamed', timeAddedAt: {'12:00': new Date()}})).status, 403);
  const {timeAddedAt: _, ...dropped} = {...first, revision: 3};
  assert.equal((await write('medications/m1', 'alice', dropped)).status, 403, 'dropped map');
  assert.equal((await write('medications/m1', 'alice',
    {...first, revision: 3, name: 'Renamed fictional vitamin'})).status, 200);
  // Second edit adds 18:00: 12:00 keeps its ORIGINAL entry.
  const now = new Date();
  const second = medication({scheduledTimes: ['08:00', '12:00', '18:00', '20:00'], revision: 4,
    name: 'Renamed fictional vitamin', scheduleChangedAt: now,
    timeAddedAt: {'12:00': at12, '18:00': now}});
  assert.equal((await write('medications/m1', 'alice',
    {...second, timeAddedAt: {'12:00': now, '18:00': now}})).status, 403, 'rewrite kept entry');
  assert.equal((await write('medications/m1', 'alice', second)).status, 200);
  // Remove 12:00: its entry must go with it.
  const later = new Date();
  const third = medication({scheduledTimes: ['08:00', '18:00', '20:00'], revision: 5,
    name: 'Renamed fictional vitamin', scheduleChangedAt: later, timeAddedAt: {'18:00': now}});
  assert.equal((await write('medications/m1', 'alice',
    {...third, timeAddedAt: {'12:00': at12, '18:00': now}})).status, 403, 'entry for removed time');
  assert.equal((await write('medications/m1', 'alice',
    {...third, timeAddedAt: {}})).status, 403, 'kept entry removed');
  assert.equal((await write('medications/m1', 'alice', third)).status, 200);
});

test('timeAddedAt: older documents and stock receipts keep working (FIX-08)', async () => {
  // Pre-FIX-08 / legacy document: no createdAt, scheduleChangedAt or map.
  assert.equal((await write('medications/old', 'ADMIN', legacy())).status, 200);
  const now = new Date();
  const {createdAt, ...withAdded} = medication({revision: 2,
    scheduledTimes: ['08:00', '12:00', '20:00'], scheduleChangedAt: now, timeAddedAt: {'12:00': now}});
  assert.equal((await write('medications/old', 'alice', withAdded)).status, 200);
  // A stock deduction (receipt + medication in one commit) keeps the map.
  assert.equal((await write('medications/m1', 'alice', medication())).status, 200);
  const first = added();
  assert.equal((await write('medications/m1', 'alice', first)).status, 200);
  const commit = (doc) => request('POST', ':commit', auth('alice'), {writes: [
    {update: {name: docName('medications/m1'), fields: fields(doc)}, currentDocument: {exists: true}},
    {update: {name: docName('medications/m1/consumptions/m1_20261127_1200'),
      fields: fields({patientId: 'alice', doseRecordId: 'm1_20261127_1200', units: 1, revision: 3})},
     currentDocument: {exists: false},
     updateTransforms: [{fieldPath: 'createdAt', setToServerValue: 'REQUEST_TIME'}]},
  ]});
  const {timeAddedAt: __, ...withoutMap} = {...first, stockAmount: 7, revision: 3};
  assert.equal((await commit(withoutMap)).status, 403, 'deduction dropping the map');
  assert.equal((await commit({...first, stockAmount: 7, revision: 3})).status, 200);
});

test('timeAddedAt: valid edits at the maximum of 24 daily times (FIX-08)', async () => {
  const pad = (h) => String(h).padStart(2, '0') + ':00';
  const even = Array.from({length: 12}, (_, i) => pad(i * 2));      // 00:00, 02:00, ...
  const all = Array.from({length: 24}, (_, i) => pad(i));           // 00:00 .. 23:00
  const odd = all.filter((t) => !even.includes(t));
  assert.equal((await write('medications/max', 'alice',
    medication({scheduledTimes: even}))).status, 200);
  const now = new Date();
  const entries = Object.fromEntries(odd.map((t) => [t, now]));
  // One wrong value among the 12 new entries is denied.
  const wrong = {...entries, [odd[11]]: new Date(now.getTime() - 60 * 1000)};
  assert.equal((await write('medications/max', 'alice', medication({scheduledTimes: all,
    revision: 2, scheduleChangedAt: now, timeAddedAt: wrong}))).status, 403, 'one bad value');
  // All 12 new times with the edit moment: accepted at 24 times.
  assert.equal((await write('medications/max', 'alice', medication({scheduledTimes: all,
    revision: 2, scheduleChangedAt: now, timeAddedAt: entries}))).status, 200, '24 times');
  // A later name-only edit at 24 times keeps the map.
  assert.equal((await write('medications/max', 'alice', medication({scheduledTimes: all,
    revision: 3, name: 'Renamed fictional vitamin', scheduleChangedAt: now,
    timeAddedAt: entries}))).status, 200, 'name edit at 24 times');
  // Over the maximum is still denied.
  assert.equal((await write('medications/max', 'alice', medication({
    scheduledTimes: [...all, '23:30'], revision: 4, scheduleChangedAt: new Date(),
    timeAddedAt: {...entries, '23:30': new Date()}}))).status, 403, '25 times');
});
