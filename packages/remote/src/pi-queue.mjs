import { AsyncLocalStorage } from 'node:async_hooks';

// Pi 1.10.0 has no public operation to edit a pending queue entry. Keep access to its
// two native queues here, and edit only if the native messages and labels still agree.
export function bindPiQueue(session) {
  const context = new AsyncLocalStorage();
  for (const method of ['steer', 'followUp']) {
    const enqueue = session.agent[method];
    session.agent[method] = function(message) {
      enqueue.call(this, message);
      const input = context.getStore();
      if (input?.mode === method && input.capture) {
        const capture = input.capture;
        input.capture = undefined;
        capture(message);
      }
    };
  }
  const text = message => message?.content?.[0]?.type === 'text' ? message.content[0].text : undefined;
  function queues(mode) {
    return mode === 'steer'
      ? [session.agent.steeringQueue?.messages, session.getSteeringMessages()]
      : [session.agent.followUpQueue?.messages, session.getFollowUpMessages()];
  }
  const aligned = (messages, labels) => Array.isArray(messages) && Array.isArray(labels) &&
    messages.length === labels.length && messages.every((message, index) => text(message) === labels[index]);
  return {
    async enqueue(mode, prompt, images, capture) {
      const input = { mode, capture };
      try { await context.run(input, () => session[mode](prompt, images)); }
      finally { input.capture = undefined; }
    },
    edit(mode, message, promote = false) {
      const [source, labels] = queues(mode);
      const [target, steering] = queues('steer');
      if (!message || !aligned(source, labels) || (promote && (mode !== 'followUp' || !aligned(target, steering)))) return false;
      const index = source.indexOf(message);
      if (index < 0) return false; // Pi already took this exact message, even if another has the same text.
      source.splice(index, 1);
      const [label] = labels.splice(index, 1);
      if (promote) { target.push(message); steering.push(label); }
      return true;
    },
  };
}
