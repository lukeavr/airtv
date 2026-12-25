declare module 'webos-service' {
  export interface Message {
    payload: any;
    uniqueToken: string;
    isSubscription: boolean;
    respond(reply: object): void;
  }
  export interface Method {
    on(event: 'request' | 'cancel', handler: (message: Message) => void): void;
  }
  export default class Service {
    constructor(id: string);
    activityManager: { create(name: string, done: (activity: unknown) => void): void };
    register(name: string, request?: (message: Message) => void, cancel?: (message: Message) => void): Method;
    call(uri: string, params: object, done: (message: { payload: any }) => void): void;
  }
}
