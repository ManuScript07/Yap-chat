// Run against the disposable Supabase project yap_feed_counter_split.
// Every timed operation uses the same public RPC as an authenticated client.
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { performance } from 'node:perf_hooks';

const project = 'yap_feed_counter_split';
const args = ['exec', '-i', `supabase_db_${project}`, 'psql', '-XqAt', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1'];
const appName = `feed_counts_${randomUUID().replaceAll('-', '').slice(0, 8)}`;
const sessions = 32;
const rounds = 3;
const quote = id => `'${id}'`;

function sql(query) {
  const result = spawnSync('docker', args, {
    input: `set statement_timeout = '15s';\n${query}\n`,
    encoding: 'utf8',
    timeout: 20000,
  });
  assert.equal(result.status, 0, result.stderr || String(result.error));
  return result.stdout.trim();
}

function client(actor, posts, operations) {
  const [post] = posts;
  const process = spawn('docker', args);
  const ready = Promise.withResolvers();
  let output = '';
  let error = '';
  const timer = setTimeout(() => process.kill(), 30000);
  process.stdout.on('data', data => {
    output += data;
    if (output.includes('BENCH_READY')) ready.resolve();
  });
  process.stderr.on('data', data => { error += data; });
  const done = new Promise((resolve, reject) => {
    process.on('error', reject);
    process.on('close', code => {
      clearTimeout(timer);
      if (code !== 0 || !output.includes('BENCH_READY')) {
        reject(Error(error || `psql exited ${code}`));
      } else {
        resolve(output);
      }
    });
  });
  done.catch(ready.reject);
  process.stdin.on('error', ready.reject);
  const deliveries = posts.map((id, index) =>
    `select public.get_feed_post('${id}')->>'delivery_id' as delivery_${index}\n\\gset`).join('\n');
  process.stdin.write(`set application_name = '${appName}'; set statement_timeout = '15s';
    set role authenticated; select set_config('request.jwt.claim.sub','${actor}',false);
    ${deliveries}
    select 'BENCH_READY';\n`);
  return {
    ready: ready.promise,
    done,
    start() {
      process.stdin.end(operations.map(kind => {
        const id = randomUUID();
        const rpc = {
          like: `public.apply_feed_action('${id}', :'delivery_0', 'like', 0)`,
          comment: `public.create_feed_comment('${id}','${post}','Benchmark comment')`,
          repost: `public.create_feed_repost('${id}','${post}','','public','en')`,
          read: `public.get_feed_post('${post}')`,
          report: `public.submit_feed_content_report('${id}','post','${post}','spam')`,
          view: `public.record_feed_events(jsonb_build_array(${posts.map((_, index) =>
            `jsonb_build_object('event_id','${randomUUID()}','delivery_id',:'delivery_${index}',
              'kind','impression','visible_ms',1000,'visible_fraction',1)`).join(',')}))`,
        }[kind];
        return `\\echo sample_${kind}\n\\timing on\nselect ${rpc};\n\\timing off`;
      }).join('\n') + '\n');
    },
  };
}

function percentiles(samples) {
  const sorted = samples.slice().sort((a, b) => a - b);
  const at = p => sorted[Math.ceil(sorted.length * p) - 1];
  return { count: sorted.length, p50_ms: at(.5), p95_ms: at(.95), p99_ms: at(.99) };
}

function collect(output, samples) {
  let kind;
  for (const line of output.split(/\r?\n/)) {
    if (line.startsWith('sample_')) kind = line.slice(7);
    const time = /^Time: ([\d.]+) ms/.exec(line);
    if (time && kind) {
      (samples[kind] ??= []).push(Number(time[1]));
      kind = undefined;
    }
  }
}

const owners = Array.from({ length: 8 }, () => randomUUID());
const [owner] = owners;
const actors = Array.from({ length: sessions }, () => randomUUID());
const users = [...owners, ...actors];
const mixed = ['like', 'comment', 'repost'];
const telemetry = ['like', 'view', 'report'];
const cases = [
  ['different_posts', mixed, true],
  ['same_post', mixed, false],
  ['same_post_likes', ['like'], false],
  ['same_post_comments', ['comment'], false],
  ['same_post_reposts', ['repost'], false],
  ['same_post_reads', ['read'], false],
  ['same_post_fixed_admission', mixed, false, true],
];
const viewCases = [
  ['same_post_views', telemetry, false, true],
  ['same_author_views', telemetry, false, true, 'same_author'],
  ['different_author_views', telemetry, false, true, 'different_authors'],
];
const requestedCase = process.argv[2];
const selected = requestedCase ? [...cases, ...viewCases].filter(([name]) => name === requestedCase) : cases;
assert(selected.length > 0, `Unknown benchmark case: ${requestedCase}`);

assert.equal(sql("select current_setting('server_version_num')::integer >= 170000;"), 't');
const deadlocks = () => Number(sql("select deadlocks from pg_stat_database where datname = current_database();"));
const initialDeadlocks = deadlocks();
try {
  sql(`insert into auth.users(id,is_sso_user,is_anonymous,raw_user_meta_data)
    values ${users.map(id => `('${id}',false,false,'{}')`).join(',')};`);
  for (const [scenario, kinds, spread, singleRequest, viewBatch] of selected) {
    const samples = {};
    const bursts = [];
    const sampleCounts = Object.fromEntries(kinds.map(kind => [kind, 0]));
    // Fixed admission gives comparable arrivals even if the RPCs in another
    // lane finish sooner and would otherwise admit a dependent next request.
    const repetitions = singleRequest ? rounds * kinds.length : rounds;
    for (let round = 0; round < repetitions; round++) {
      const posts = Array.from({ length: viewBatch ? 8 : spread ? sessions : 1 }, () => randomUUID());
      sql(`insert into feed.posts(id,author_id,text,audience,language,creation_request)
        values ${posts.map((id, index) =>
          `('${id}','${viewBatch === 'different_authors' ? owners[index] : owner}',
             'Benchmark post','public','en','[]')`).join(',')};
        insert into recsys.post_statistics(post_id,impressions) select id,1 from unnest(array[${posts.map(quote).join(',')}]::uuid[]) as p(id);`);
      const work = actors.map((actor, index) => {
        const start = (index + round) % kinds.length;
        const ops = singleRequest ? [kinds[start]] : [...kinds.slice(start), ...kinds.slice(0, start)];
        for (const kind of ops) sampleCounts[kind]++;
        const targets = viewBatch && ops.includes('view')
          ? (index % 2 ? posts.toReversed() : posts)
          : [posts[spread ? index : 0]];
        return { actor, ops, targets };
      });
      const clients = work.map(({ actor, ops, targets }) => client(actor, targets, ops));
      await Promise.all(clients.map(connection => connection.ready));
      if (kinds.includes('view')) {
        sql(`update recsys.deliveries set delivered_at = statement_timestamp() - interval '2 seconds'
          where post_id in (${posts.map(quote).join(',')});`);
      }
      const started = performance.now();
      clients.forEach(connection => connection.start());
      const results = await Promise.all(clients.map(connection => connection.done));
      bursts.push(Math.round(performance.now() - started));
      results.forEach(output => collect(output, samples));

      for (const post of posts) {
        const totals = JSON.parse(sql(`select set_config('request.jwt.claim.sub','${owner}',false);
          select jsonb_build_array(p->'like_count',p->'comment_count',p->'repost_count',p->'view_count')
          from (select private.feed_post_json(post) p from feed.posts post where id='${post}') q;`).split(/\r?\n/).at(-1));
        const total = kind => work.filter(job => job.targets.includes(post) && job.ops.includes(kind)).length;
        const [likes, comments, reposts] = mixed.map(total);
        assert.deepEqual(totals, [likes, comments, reposts, 1 + total('view')]);
      }
      if (kinds.includes('report')) {
        const reports = work.filter(job => job.ops.includes('report')).length;
        assert.equal(Number(sql(`select count(*) from private.user_reports
          where target_type='post' and content_id in (${posts.map(quote).join(',')});`)), reports);
      }
    }
    assert.deepEqual(Object.keys(samples).sort(), kinds.slice().sort());
    for (const [kind, values] of Object.entries(samples)) assert.equal(values.length, sampleCounts[kind]);
    console.log(JSON.stringify({ scenario, bursts_ms: bursts, operations: Object.fromEntries(
      Object.entries(samples).map(([kind, values]) => [kind, percentiles(values)]),
    ) }));
  }
  assert.equal(deadlocks(), initialDeadlocks, 'The benchmark introduced a database deadlock');
} finally {
  sql(`delete from auth.users where id in (${users.map(quote).join(',')});`);
}
