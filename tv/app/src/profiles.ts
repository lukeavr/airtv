import type { ProfileCard } from '../../../shared/internal';
import type { Profile } from '../../../shared/protocol';
import { call, SERVICE } from './luna';
import { button, el } from './ui';

/** As in the service, which has the last word. */
const MOST = 8;
const NAME_LENGTH = 24;

/** A circle in the profile's colour, with its first letter, or its number while it has no name of its own. */
export function avatar({ name, colour }: Profile, className = ''): HTMLElement {
  const letter = /^Profile (\d+)$/.exec(name)?.[1] ?? Array.from(name.trim())[0]?.toUpperCase() ?? '';
  const node = el('span', `avatar ${className}`, letter);
  node.style.background = colour;
  return node;
}

type View = { name: 'who' } | { name: 'list' } | { name: 'edit'; id?: string; from: 'who' | 'list' } | { name: 'remove'; id: string };

/** The question who is watching, and the page where profiles are made, renamed and removed. */
export class ProfileScreens {
  all: ProfileCard[] = [];
  /** The profile that is on the screen. */
  current = '';
  private view: View = { name: 'list' };
  private isBusy = false;

  /** `done` is called once a profile was chosen, or the page was left. */
  constructor(private stage: HTMLElement, private done: () => void) {}

  get active(): ProfileCard | undefined {
    return this.find(this.current);
  }

  private find(id: string): ProfileCard | undefined {
    return this.all.find((profile) => profile.id === id);
  }

  /** `who` asks who is watching. `list` is the page behind the icon. */
  open(name: 'who' | 'list'): void {
    this.view = { name };
    this.isBusy = false;
  }

  /** Whether Back stayed within these screens. */
  back(): boolean {
    const { view } = this;
    if (view.name === 'who') return false;
    if (view.name === 'list') this.done();
    else this.go({ name: view.name === 'edit' ? view.from : 'list' });
    return true;
  }

  private go(view: View): void {
    this.view = view;
    this.draw();
  }

  draw(): void {
    const { view } = this;
    const focus = (document.activeElement as HTMLElement | null)?.dataset.id;
    // Another device can change the profiles while a name is being typed.
    if (view.name === 'edit' && this.stage.querySelector('.profiles input')) return;
    if ((view.name === 'edit' && view.id && !this.find(view.id)) || (view.name === 'remove' && !this.find(view.id))) this.view = { name: 'list' };
    const page = this.view.name === 'who' ? this.drawWho() : this.view.name === 'edit' ? this.drawEdit(this.view.id) : this.view.name === 'remove' ? this.drawRemove(this.find(this.view.id)!) : this.drawList();
    page.classList.add('page', 'profiles');
    this.stage.replaceChildren(page);
    const again = focus && this.stage.querySelector<HTMLElement>(`[data-id="${CSS.escape(focus)}"]`);
    (again || this.stage.querySelector<HTMLElement>('[data-first]') || this.stage.querySelector<HTMLElement>('input, button'))?.focus();
  }

  private button(id: string, className: string, press: () => void, ...children: (Node | string)[]): HTMLButtonElement {
    const node = button(className, press, ...children);
    node.dataset.id = id;
    return node;
  }

  private drawWho(): HTMLElement {
    const people = this.all.map((profile) => {
      const node = this.button(`who:${profile.id}`, 'person', () => this.choose(profile.id), avatar(profile, 'large'), el('span', 'name', profile.name));
      if (profile.id === this.current) node.dataset.first = '';
      return node;
    });
    const add = this.button('who:add', 'person', () => this.go({ name: 'edit', from: 'who' }), el('span', 'avatar large add', '+'), el('span', 'name', 'Add profile'));
    return el('main', 'centred', el('h1', '', 'Who is watching?'), el('div', 'people', ...people, this.all.length < MOST && add));
  }

  private drawList(): HTMLElement {
    const rows = this.all.map((profile) => {
      const isCurrent = profile.id === this.current;
      const devices = profile.devices.length ? profile.devices.map(({ name }) => name).join(', ') : 'No iPhone or iPad linked';
      const choose = this.button(`choose:${profile.id}`, 'pill', () => this.choose(profile.id), 'Switch to');
      return el(
        'div', 'profile',
        avatar(profile),
        el('div', 'person-line', el('span', 'name', profile.name), el('span', 'quiet', isCurrent ? `Watching now  ·  ${devices}` : devices)),
        !isCurrent && choose,
        this.button(`rename:${profile.id}`, 'pill', () => this.go({ name: 'edit', id: profile.id, from: 'list' }), 'Rename'),
        this.all.length > 1 && this.button(`remove:${profile.id}`, 'pill', () => this.go({ name: 'remove', id: profile.id }), 'Remove'),
      );
    });
    const add = this.button('add', 'pill', () => this.go({ name: 'edit', from: 'list' }), 'Add profile');
    const back = this.button('back', 'pill', () => this.done(), 'Back');
    back.dataset.first = '';
    return el(
      'main', '',
      el('header', '', el('h1', '', 'Profiles')),
      el('p', 'quiet', 'Each profile has its own library, history, Trakt and addons on this TV, and its own iPhones and iPads.'),
      el('div', 'list', ...rows),
      el('div', 'row', this.all.length < MOST && add, back),
    );
  }

  private drawEdit(id?: string): HTMLElement {
    const field = el('input', 'search');
    Object.assign(field, { type: 'text', value: id ? this.find(id)!.name : '', placeholder: 'Name', maxLength: NAME_LENGTH });
    field.dataset.first = '';
    return el(
      'main', 'centred',
      el('h1', '', id ? 'Rename profile' : 'New profile'),
      field,
      el('div', 'row', this.button('save', 'pill', () => void this.save(), 'Save'), this.button('cancel', 'pill', () => this.back(), 'Cancel')),
    );
  }

  private drawRemove(profile: ProfileCard): HTMLElement {
    const cancel = this.button('cancel', 'pill', () => this.back(), 'Cancel');
    cancel.dataset.first = '';
    return el(
      'main', 'centred',
      el('div', 'headline',
        el('h1', '', `Remove ${profile.name}?`),
        el('p', '', 'Its history, library and sign-ins on this TV are deleted, and its iPhones and iPads are unlinked from it. Nothing changes on those devices, in TorBox or on Trakt.')),
      el('div', 'row', this.button('remove', 'pill', () => {
        void call(`${SERVICE}/removeProfile`, { id: profile.id });
        this.go({ name: 'list' });
      }, 'Remove'), cancel),
    );
  }

  private choose(id: string): void {
    if (id !== this.current) void call(`${SERVICE}/chooseProfile`, { id });
    this.done();
  }

  /** Also called for OK on the TV's keyboard. */
  async save(): Promise<void> {
    const { view } = this;
    if (view.name !== 'edit' || this.isBusy) return;
    const name = this.stage.querySelector<HTMLInputElement>('.profiles input')?.value.trim() ?? '';
    this.isBusy = true;
    if (view.id) {
      if (name) await call(`${SERVICE}/renameProfile`, { id: view.id, name });
    } else {
      // Whoever makes a profile wants to use it.
      const { id } = await call(`${SERVICE}/addProfile`, { name });
      if (id) await call(`${SERVICE}/chooseProfile`, { id });
      this.isBusy = false;
      return this.view === view ? this.done() : undefined;
    }
    this.isBusy = false;
    if (this.view === view) this.go({ name: view.from });
  }
}
