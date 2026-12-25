import type { Answer } from 'dns-packet';
import multicastDns from 'multicast-dns';
import { networkInterfaces } from 'os';
import { errorName, log } from './log';

const TYPE = '_airtv._tcp.local';
const LIST = '_services._dns-sd._udp.local';

/** Lets the iPad find the TV by name (Bonjour). */
export class Discovery {
  private mdns?: multicastDns.MulticastDNS;
  private host: string;

  constructor(private tvId: string, private name: string, private port: number) {
    this.host = `airtv-${tvId.slice(0, 8)}.local`;
  }

  start(): void {
    try {
      this.mdns = multicastDns();
    } catch (error) {
      log(`Discovery not available: ${errorName(error)}`);
      return;
    }
    this.mdns.on('error', (error) => log(`Discovery: ${errorName(error)}`));
    this.mdns.on('warning', () => {});
    this.mdns.on('query', (query, sender) => {
      for (const question of query.questions) {
        const answers = this.answersFor(question.name.toLowerCase(), question.type);
        if (!answers.length) continue;
        // A question from another port comes from a simple client, which expects a direct reply.
        if (sender.port !== 5353) this.mdns?.respond({ id: query.id, questions: [question], ...this.reply(answers) } as any, sender);
        this.mdns?.respond(this.reply(answers));
      }
    });
    this.announce();
  }

  rename(name: string): void {
    // A lifetime of 0 tells other devices to forget the old name.
    this.mdns?.respond([{ name: TYPE, type: 'PTR', ttl: 0, data: this.instance }]);
    this.name = name;
    this.announce();
  }

  private announce(): void {
    const send = () => this.mdns?.respond(this.reply(this.answersFor(TYPE, 'PTR')));
    send();
    setTimeout(send, 1000);
  }

  private get instance(): string {
    // A full stop would split the name in two.
    return `${this.name.replace(/\./g, ' ')}.${TYPE}`;
  }

  private answersFor(name: string, type: string): Answer[] {
    const wants = (kind: string) => type === kind || type === 'ANY';
    const pointer: Answer = { name: TYPE, type: 'PTR', ttl: 120, data: this.instance };
    if (name === TYPE && wants('PTR')) return [pointer];
    if (name === LIST && wants('PTR')) return [{ name: LIST, type: 'PTR', ttl: 120, data: TYPE }];
    if (name === this.instance.toLowerCase()) return this.details().filter((answer) => wants(answer.type));
    if (name === this.host && wants('A')) return this.addresses();
    return [];
  }

  private reply(answers: Answer[]): { answers: Answer[]; additionals: Answer[] } {
    return { answers, additionals: [...this.details(), ...this.addresses()].filter((extra) => !answers.includes(extra)) };
  }

  private details(): Answer[] {
    return [
      { name: this.instance, type: 'SRV', ttl: 120, data: { target: this.host, port: this.port, priority: 0, weight: 0 } },
      { name: this.instance, type: 'TXT', ttl: 120, data: ['v=1', `id=${this.tvId}`] },
    ];
  }

  private addresses(): Answer[] {
    return Object.values(networkInterfaces())
      .flatMap((list) => list ?? [])
      .filter((address) => address.family === 'IPv4' && !address.internal)
      .map((address) => ({ name: this.host, type: 'A', ttl: 120, data: address.address }));
  }
}
