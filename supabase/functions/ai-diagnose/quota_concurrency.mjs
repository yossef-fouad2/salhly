// Called only by the disposable local PostgreSQL test harness. No DSN or keys.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";

export async function runAiQuotaConcurrency({ connect }) {
  const setup = await connect("ai-quota-setup");
  const customer = randomUUID();
  try {
    await setup.query(
      `insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
      values($1,'authenticated','authenticated',$2,'{}','{"full_name":"AI quota race","role":"customer"}',now(),now())`,
      [customer, `${customer}@example.invalid`],
    );
    const workers = await Promise.all(
      Array.from({ length: 12 }, (_, i) => connect(`ai-quota-${i}`)),
    );
    try {
      for (const worker of workers) await worker.query("set role service_role");
      const race = () =>
        Promise.all(
          workers.map(async (worker) =>
            (await worker.query(
              "select public.consume_ai_assistance_quota($1) as allowed",
              [customer],
            )).rows[0].allowed
          ),
        );
      // Race the first insert as well as the subsequent row lock/update.
      assert.equal(
        (await race()).filter(Boolean).length,
        5,
        "first-use race permits exactly five",
      );
      assert.deepEqual(
        (await setup.query(
          "select minute_count,day_count from public.ai_assistance_quotas where user_id=$1",
          [customer],
        )).rows,
        [{ minute_count: 5, day_count: 5 }],
      );
      for (let window = 0; window < 3; window++) {
        await setup.query(
          "update public.ai_assistance_quotas set minute_started_at=clock_timestamp()-interval '61 seconds' where user_id=$1",
          [customer],
        );
        assert.equal(
          (await race()).filter(Boolean).length,
          5,
          "minute race permits five",
        );
      }
      await setup.query(
        "update public.ai_assistance_quotas set minute_started_at=clock_timestamp()-interval '61 seconds' where user_id=$1",
        [customer],
      );
      assert.equal(
        (await race()).filter(Boolean).length,
        0,
        "daily cap survives concurrent minute reset",
      );
      assert.equal(
        (await setup.query(
          "select day_count from public.ai_assistance_quotas where user_id=$1",
          [customer],
        )).rows[0].day_count,
        20,
      );
      // An aborted server transaction cannot leak a quota increment.
      await setup.query(
        "update public.ai_assistance_quotas set minute_started_at=clock_timestamp()-interval '61 seconds',day_started_at=clock_timestamp()-interval '25 hours' where user_id=$1",
        [customer],
      );
      await workers[0].query("begin");
      assert.equal(
        (await workers[0].query(
          "select public.consume_ai_assistance_quota($1) as allowed",
          [customer],
        )).rows[0].allowed,
        true,
      );
      await workers[0].query("rollback");
      assert.equal(
        (await setup.query(
          "select day_count from public.ai_assistance_quotas where user_id=$1",
          [customer],
        )).rows[0].day_count,
        20,
      );
      console.log(
        "PASS AI quota: 12 independent sessions, first insert race, minute/day limits, rollback atomicity",
      );
      return 4;
    } finally {
      await Promise.all(workers.map((worker) => worker.end()));
    }
  } finally {
    await setup.query("delete from auth.users where id=$1", [customer]);
    await setup.end();
  }
}
