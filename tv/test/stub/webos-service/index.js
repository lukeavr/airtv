// Stands in for the TV's service framework and its database. Runs inside the service's own process.
// Calls arrive as JSON lines over HTTP: POST /<method> streams one line for each reply.
const http = require('http');
const fs = require('fs');

const file = process.env.STUB_DATABASE;
const rows = () => (fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : {});
// In one step, so that a test never reads half a file.
const write = (all) => {
  fs.writeFileSync(`${file}.new`, JSON.stringify(all));
  fs.renameSync(`${file}.new`, file);
};
let made = false;
let count = Date.now();
const FAIL = { returnValue: false, errorCode: -3970 };

const database = {
  putKind: () => ((made = true), { returnValue: true }),
  find: ({ query }) => {
    const all = Object.values(rows());
    const from = Number(query.page || 0);
    const next = from + 2 < all.length ? { next: String(from + 2) } : {};
    return { returnValue: true, results: all.slice(from, from + 2), ...next };
  },
  put: ({ objects }) => {
    const all = rows();
    const results = objects.map((row) => {
      const id = `id${(count += 1)}`;
      all[id] = { ...row, _id: id };
      return { id, rev: 1 };
    });
    write(all);
    return { returnValue: true, results };
  },
  merge: ({ objects }) => {
    const all = rows();
    if (objects.some((row) => !all[row._id])) return FAIL;
    objects.forEach((row) => Object.assign(all[row._id], row));
    write(all);
    return { returnValue: true };
  },
  del: ({ ids }) => {
    const all = rows();
    ids.forEach((id) => delete all[id]);
    write(all);
    return { returnValue: true };
  },
};

class Service {
  constructor() {
    this.methods = {};
    this.activityManager = { create: (name, done) => done({}) };
    let token = 0;
    http
      .createServer((request, response) => {
        let body = '';
        request.on('data', (part) => (body += part));
        request.on('end', () => {
          const method = this.methods[request.url.slice(1)];
          const payload = JSON.parse(body || '{}');
          const message = {
            payload,
            uniqueToken: String((token += 1)),
            isSubscription: !!payload.subscribe,
            respond: (reply) => (payload.subscribe ? response.write(`${JSON.stringify(reply)}\n`) : response.end(JSON.stringify(reply))),
          };
          method.request(message);
          if (payload.subscribe) response.on('close', () => method.cancel(message));
        });
      })
      .listen(Number(process.env.STUB_PORT), '127.0.0.1');
  }

  register(name, request, cancel) {
    this.methods[name] = { request, cancel };
  }

  call(uri, params, done) {
    const name = uri.split('/').pop();
    setTimeout(() => done({ payload: made || name === 'putKind' ? database[name](params) : FAIL }), 5);
  }
}

module.exports = Service;
