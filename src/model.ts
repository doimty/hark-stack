export type Provider = 'apple' | 'google';
export interface Upload { name: string; mimeType: string; dataBase64: string; size: number }
export interface Message {
  role: 'user'|'assistant'; content: string; createdAtMs: number;
  media?: { kind:string; url:string; name?:string|null }[];
}
export interface Account {
  id:string; alias:string; email?:string|null; legacy:boolean; expired:boolean;
  quota?:{
    planLabel:string; planValue:string; planSubtext?:string|null; planUsedPercent?:number|null;
    extraLabel?:string|null; extraValue?:string|null; extraSubtext?:string|null; extraUsedPercent?:number|null;
  }|null;
  messages:Message[];
  approval?:{summary:string;options:{label:string;destructive:boolean}[]}|null;
}
export interface View {
  accounts:Account[]; active:string|null; loading:boolean; error:string;
  busy:Record<string,string>; progress:Record<string,string>;
}
export interface API {
  select(id:string|null):void; dismiss():void; reload():Promise<boolean>;
  login(provider:Provider,id?:string):Promise<boolean>;
  refresh(id:string):Promise<boolean>; remove(id:string):Promise<boolean>;
  clear(id:string):Promise<boolean>; stop(id:string):Promise<boolean>;
  rename(id:string,alias:string):Promise<boolean>;
  send(id:string,text:string,files:Upload[]):Promise<boolean>;
  approve(id:string,index:number):Promise<boolean>; open(url:string):Promise<boolean>;
}
