// Uses only Node built-ins. No application/runtime dependencies are introduced.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');

const root = path.resolve(__dirname, '../..');
function loadService(file, client) {
  const logs = [];
  const window = { CheongchunCampus: {
    config: { supabaseConfig: {
      reviewSubmissionsTable: 'review_submissions',
      applicationSubmissionsTable: 'application_submissions',
      siteSettingsTable: 'site_settings', datesTable: 'dates',
    } }, services: { getSupabaseClient: () => client },
  } };
  const context = vm.createContext({ window, console: {
    info: (...args) => logs.push(args), warn: (...args) => logs.push(args),
  } });
  vm.runInContext(fs.readFileSync(path.join(root, 'public/src/js/services', file), 'utf8'), context);
  return { services: window.CheongchunCampus.services, logs };
}
const plain = (value) => JSON.parse(JSON.stringify(value));

test('review RPC projection discards unexpected private response fields', async () => {
  const calls = [];
  const { services } = loadService('review-form-service.js', {
    rpc: async (...args) => {
      calls.push(args);
      return { data: [{ id: 'p1', participant_number: '남자 1번', gender: '남성',
        name: 'PRIVATE', kakao_id: 'PRIVATE', nickname: 'PRIVATE', submission_id: 'PRIVATE' }], error: null };
    },
    from: () => { throw new Error('Legacy View must not be queried'); },
  });
  assert.deepEqual(plain(await services.getReviewParticipants('event')), [
    { id: 'p1', participant_number: '남자 1번', gender: '남성' },
  ]);
  assert.deepEqual(plain(calls), [['get_review_participants', { p_date_id: 'event' }]]);
});

test('review stores typed identity and existing choice FK/number contract', async () => {
  let inserted;
  const { services } = loadService('review-form-service.js', {
    rpc: async () => ({ data: [
      { id: 'self', participant_number: '남자 1번', gender: '남성', name: 'PRIVATE' },
      { id: 'choice', participant_number: '여자 1번', gender: '여성', kakao_id: 'PRIVATE' },
    ], error: null }),
    from: (table) => {
      assert.equal(table, 'review_submissions');
      return { insert: async (row) => { inserted = row; return { error: null }; } };
    },
  });
  await services.submitReview({ date_id: 'event', participant_number: '남자 1번',
    name: 'SELF_REPORTED', invite_kakao_id: 'SELF_CONTACT', first_choice: '여자 1번' });
  assert.equal(inserted.reviewer_name, 'SELF_REPORTED');
  assert.equal(inserted.invite_kakao_id, 'SELF_CONTACT');
  assert.equal(inserted.reviewer_participant_id, 'self');
  assert.equal(inserted.first_choice_participant_id, 'choice');
  assert.equal(inserted.first_choice, '여자 1번');
  for (const key of ['reviewer_submission_id','reviewer_nickname','first_choice_name',
    'first_choice_kakao_id','second_choice_name','third_choice_name']) {
    assert.equal(Object.hasOwn(inserted, key), false, key);
  }
  assert.equal(JSON.stringify(inserted).includes('PRIVATE'), false);
});

test('review RPC failure propagates without inserting a partial response', async () => {
  const error = new Error('Fixture unavailable');
  const { services } = loadService('review-form-service.js', {
    rpc: async () => ({ error }),
    from: () => { throw new Error('Unexpected write'); },
  });
  await assert.rejects(services.submitReview({ date_id: 'event' }), error);
});

test('disabled review client never logs its payload', async () => {
  const { services, logs } = loadService('review-form-service.js', null);
  assert.deepEqual(plain(await services.submitReview({ name: 'PRIVATE' })), { stored: false });
  assert.equal(logs.length, 0);
});

test('closed applications reject before file upload and INSERT', async () => {
  const { services } = loadService('application-form-service.js', {
    from: (table) => {
      assert.equal(table, 'site_settings');
      const builder = { select: () => builder, eq: () => builder,
        maybeSingle: async () => ({ data: { enabled: false }, error: null }) };
      return builder;
    },
    storage: { from: () => { throw new Error('Unexpected upload'); } },
  });
  await assert.rejects(services.submitApplication({}, { files: [{}] }), /현재 신청 기간/);
});

test('application errors close availability and never upload', async () => {
  const { services } = loadService('application-form-service.js', {
    from: () => { throw new Error('Fixture unavailable'); },
  });
  assert.equal(await services.isApplicationOpen(), false);
});

test('open application service excludes administrative columns even if input has them', async () => {
  let inserted;
  const { services } = loadService('application-form-service.js', {
    from: (table) => {
      assert.equal(table, 'application_submissions');
      return { insert: async (row) => { inserted = row; return { error: null }; } };
    },
  });
  services.isApplicationOpen = async () => true;
  await services.submitApplication({ name: 'SYNTHETIC', program_type: '1:1 카톡 소개팅',
    payment_status: 'paid', selection_status: 'selected', matching_status: 'matched', admin_note: 'forged' });
  for (const key of ['payment_status','selection_status','matching_status','admin_note']) {
    assert.equal(Object.hasOwn(inserted, key), false, key);
  }
  // Raw payload remains untrusted; Phase 1-2/server input validation is separate.
});

test('admin matching and votes remain identical without private participant snapshots', () => {
  const source = fs.readFileSync(path.join(root, 'public/src/js/pages/review-admin-page.js'), 'utf8');
  const element = () => ({ classList: { toggle() {} }, addEventListener() {} });
  const window = { CheongchunCampus: { services: { getSupabaseClient: () => ({
    auth: { getSession: async () => ({ data: { session: null } }) },
  }) } } };
  const context = vm.createContext({ window, document: {
    getElementById: element, querySelectorAll: () => [],
  }, Intl });
  // Expose private functions only in this test VM; production code is unchanged.
  const marker = '  elements.loginForm.addEventListener';
  assert.ok(source.includes(marker));
  vm.runInContext(source.replace(marker, `
    window.CheongchunCampus.testMatching = {
      calculate(input) {
        state.rows = input.map(normalizeReview);
        return {
          pairs: getMutualPairs(state.rows).map(p => [p.first.participant_number,p.second.participant_number,p.firstChoice.rank,p.secondChoice.rank]),
          votes: getVoteStats(state.rows).map(s => [s.number,s.total,s.ranks[1],s.ranks[2]])
        };
      }
    };
  ` + marker), context);
  const rows = [
    { id:'a', event_date:'2099-01-01', reviewer_name:'SELF_A', participant_number:'남자 1번', first_choice:'여자 1번' },
    { id:'b', event_date:'2099-01-01', reviewer_name:'SELF_B', participant_number:'여자 1번', second_choice:'남자 1번' },
    { id:'c', event_date:'2099-01-01', reviewer_name:'SELF_C', participant_number:'남자 2번', third_choice:'여자 1번' },
  ];
  const oldRows = rows.map(row => ({ ...row, reviewer_submission_id:'PRIVATE', reviewer_nickname:'PRIVATE',
    first_choice_name:'PRIVATE', first_choice_kakao_id:'PRIVATE', payload:{ reviewer_participant:{name:'PRIVATE'} } }));
  const calculate = window.CheongchunCampus.testMatching.calculate;
  const result = plain(calculate(rows));
  assert.deepEqual(result, plain(calculate(oldRows)));
  assert.deepEqual(result.pairs, [['남자 1번','여자 1번',1,2]]);
  assert.equal(result.votes.reduce((sum,row) => sum+row[1],0),2);
});
