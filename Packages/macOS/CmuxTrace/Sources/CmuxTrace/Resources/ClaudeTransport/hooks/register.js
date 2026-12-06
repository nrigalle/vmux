/** Carries app inputs through the plugin door and reports only transport lifecycle facts. */
let config;
let pending;
let chain = Promise.resolve();

/** Sends an ephemeral event over the bridge pipe, preserving event order. */
function report($, event) {
  if (!config) return Promise.resolve();
  chain = chain.catch(() => {}).then(async () => {
    const child = $.process.spawn({
      argv: [config.python, config.bridge, 'event', config.pipe],
      input: JSON.stringify(event) + '\n'
    });
    for await (const chunk of child) { /* Drain the event writer to completion. */ }
  });
  return chain;
}

export function register(on) {
  on('session.start', async ($, e, next) => {
    const started = await next(e);
    config = JSON.parse(await $.fs.read(`${$.plugin.root}/config.json`));
    const session = await $.session.id();
    const home = await $.env.get('CLAUDE_CONFIG_DIR') || (await $.env.get('HOME')) + '/.claude';
    let ready;
    const startup = new Promise(resolve => { ready = resolve; });
    void (async () => {
      let buffer = '';
      const child = $.process.spawn({argv: [config.python, config.bridge, 'serve', config.endpoint,
        config.pipe, config.team, session, e.cwd, home]});
      for await (const chunk of child) {
        if (chunk.stream !== 'stdout') continue;
        buffer += chunk.text;
        let end;
        while ((end = buffer.indexOf('\n')) >= 0) {
          const line = buffer.slice(0, end); buffer = buffer.slice(end + 1);
          const command = JSON.parse(line);
          if (command.ready) { ready(); continue; }
          pending = command;
          void (async () => {
            try {
              // The engine stamps cmux-transport; neither human input nor peer messaging is used.
              const result = await $.prompt.submit({text: command.text});
              await report($, {id: command.id, kind: result.drop ? 'dropped' : 'accepted'});
            } catch (error) {
              await report($, {id: command.id, kind: 'dropped'});
            }
          })();
        }
      }
    })();
    await startup;
    return started;
  });

  on('turn.start', async ($, e, next) => {
    if (e.agentId === undefined) {
      const framed = pending && e.text.startsWith('The cmux-transport plugin sent a message:\n' + pending.text + '\n\n');
      await report($, {kind: 'started', turn: e.turnId, id: framed ? pending.id : null});
    }
    return next(e);
  });
  on('turn.complete', async ($, e, next) => {
    const result = await next(e);
    if (e.agentId === undefined) await report($, {kind: 'completed', turn: e.turnId, reason: e.reason});
    return result;
  });
}
