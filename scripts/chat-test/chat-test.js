#!/usr/bin/env node
// Live chat check: two independent clients join the same room; a message sent by one must reach
// the other. Every round opens fresh connections, so with several chat replicas behind the load
// balancer the two clients regularly land on different pods - that only works when the replicas
// share rooms through Redis.
//
//   node chat-test.js <base-url> <jwt> [rounds]

const { io } = require('socket.io-client');

const [baseUrl, token, roundsArg] = process.argv.slice(2);
const rounds = Number(roundsArg) || 8;
const TIMEOUT_MS = 8000;

if (!baseUrl || !token) {
  console.error('usage: node chat-test.js <base-url> <jwt> [rounds]');
  process.exit(2);
}

const connect = () =>
  new Promise((resolve, reject) => {
    const socket = io(baseUrl, {
      transports: ['websocket'],
      forceNew: true,
      reconnection: false,
      auth: { token },
    });
    const timer = setTimeout(() => reject(new Error('connect timeout')), TIMEOUT_MS);
    socket.on('connect', () => { clearTimeout(timer); resolve(socket); });
    socket.on('connect_error', (error) => {
      clearTimeout(timer);
      // Surface the transport-level cause (for example "Unexpected server response: 502")
      const cause = error?.description?.message || error?.description?.error?.message || error?.context?.statusText;
      reject(new Error(cause ? `${error.message} (${cause})` : error.message));
    });
  });

const emitAck = (socket, event, payload) =>
  new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`${event} timeout`)), TIMEOUT_MS);
    socket.emit(event, payload, (response) => {
      clearTimeout(timer);
      if (response?.success) resolve(response);
      else reject(new Error(response?.message || `${event} rejected`));
    });
  });

const runRound = async (round) => {
  const videoId = `smoke-${Date.now()}-${round}`;
  const content = `hello from round ${round}`;
  const sender = await connect();
  const receiver = await connect();
  try {
    await emitAck(sender, 'chat:join', { videoId });
    await emitAck(receiver, 'chat:join', { videoId });

    const received = new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('receiver never got the message')), TIMEOUT_MS);
      receiver.on('chat:message', (message) => {
        if (message?.content === content) { clearTimeout(timer); resolve(); }
      });
    });

    await emitAck(sender, 'chat:message', { videoId, content });
    await received;
    return true;
  } finally {
    sender.disconnect();
    receiver.disconnect();
  }
};

(async () => {
  let passed = 0;
  for (let round = 1; round <= rounds; round += 1) {
    try {
      await runRound(round);
      passed += 1;
      console.log(`round ${round}/${rounds}: delivered`);
    } catch (error) {
      console.log(`round ${round}/${rounds}: FAILED - ${error.message}`);
    }
  }
  console.log(`chat broadcast: ${passed}/${rounds} rounds delivered`);
  process.exit(passed === rounds ? 0 : 1);
})();