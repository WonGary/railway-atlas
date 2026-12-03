// Only the encrypted envelope persists. The key and unlocked identity stay in this page.
(() => {
  "use strict";
  const key="railway-atlas-ticket-vault-v1", enabledKey=key+"-use", rounds=600000;
  const by=id=>document.getElementById(id), bytes=new TextEncoder();
  const pack=b=>btoa(String.fromCharCode(...new Uint8Array(b)));
  const unpack=s=>Uint8Array.from(atob(s),c=>c.charCodeAt(0));
  const valid=p=>p && ["JM","HZ","other"].includes(p.document) &&
    [p.name,p.number].every(s=>typeof s==="string" && s.trim() && s.length<=80 && !/[\u0000-\u001f\u007f]/u.test(s));
  let unlocked, enabled=false, generation=0, redraw=()=>{}, unlockWith=async()=>false;
  async function derive(pass,salt) {
    const base=await crypto.subtle.importKey("raw",bytes.encode(pass),"PBKDF2",false,["deriveKey"]);
    return crypto.subtle.deriveKey({name:"PBKDF2",hash:"SHA-256",salt,iterations:rounds},base,
      {name:"AES-GCM",length:256},false,["encrypt","decrypt"]);
  }
  function lock() { generation++; unlocked=undefined; redraw(); }
  function setup(refresh) {
    redraw=refresh;
    const pass=by("paperVaultPass"), name=by("paperVaultName"), number=by("paperVaultID"), doc=by("paperVaultDoc"),
      toggle=by("paperVaultUse"), msg=by("paperVaultStatus"), box=by("paperVaultFields");
    function clear() { name.value=""; number.value=""; pass.value=""; }
    let stored;
    try { stored=localStorage.getItem(key); enabled=!!stored && localStorage.getItem(enabledKey)!=="off"; } catch {}
    toggle.checked=enabled;
    const tell=s=>{msg.textContent=s;};
    if(!globalThis.crypto?.subtle) {
      box.disabled=true; tell("当前浏览器不能在此页面加密。可在票面临时填写，不会保存身份资料。");return;
    }
    if(stored) tell("密码本已锁定，输入口令后仅在当前页面使用。");
    async function action(op) {
      if(box.disabled)return;
      box.disabled=true; const epoch=generation;
      try {
        if(op==="save") {
          const p={name:name.value.trim(),number:number.value.trim(),document:doc.value};
          if(!valid(p) || pass.value.length<12 || pass.value.length>256) throw Error("请填写姓名、证件和至少 12 个字符的本地口令。");
          const old=localStorage.getItem(key);
          if(old && !unlocked) throw Error("请先解锁已有密码本，再更新资料或口令。");
          const salt=crypto.getRandomValues(new Uint8Array(16)), iv=crypto.getRandomValues(new Uint8Array(12));
          const derived=await derive(pass.value,salt);
          const ciphertext=await crypto.subtle.encrypt({name:"AES-GCM",iv},derived,bytes.encode(JSON.stringify(p)));
          if(epoch!==generation || localStorage.getItem(key)!==old) throw Error("密码本状态已改变，请重新操作。");
          localStorage.setItem(key,JSON.stringify({v:1,s:pack(salt),iv:pack(iv),c:pack(ciphertext)}));
          localStorage.setItem(enabledKey,"on"); enabled=true; toggle.checked=true; unlocked=p;clear();
          tell("已加密保存。刷新或关闭页面后需重新解锁。");
        } else {
          const raw=localStorage.getItem(key);
          if(!raw) throw Error("此浏览器还没有密码本。");
          if(raw.length>6000 || !pass.value || pass.value.length>256) throw Error("请输入本地口令，或检查密码本。");
          try {
            const e=JSON.parse(raw);
            if(e.v!==1 || typeof e.s!=="string" || typeof e.iv!=="string" || typeof e.c!=="string") throw Error();
            const salt=unpack(e.s),iv=unpack(e.iv);
            if(salt.length!==16 || iv.length!==12) throw Error();
            const derived=await derive(pass.value,salt);
            const plain=await crypto.subtle.decrypt({name:"AES-GCM",iv},derived,unpack(e.c));
            const profile=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(plain));
            if(!valid(profile) || epoch!==generation || localStorage.getItem(key)!==raw) throw Error();
            unlocked=profile;clear();tell(enabled?"已解锁。实名票将自动填入此资料。":"已解锁。可开启「自动填入实名票」。");
          } catch { unlocked=undefined; pass.value=""; throw Error("未解锁：口令不符、资料有变或密文已损坏。"); }
        }
      } catch(e) { tell(e instanceof DOMException ? "无法使用本机存储或加密服务，未写入明文。" : e.message); }
      finally { box.disabled=false;redraw(); }
    }
    by("paperVaultSave").onclick=()=>action("save"); by("paperVaultUnlock").onclick=()=>action("unlock");
    unlockWith=async value=>{ pass.value=value; await action("unlock"); return !!unlocked; };
    by("paperVaultLock").onclick=()=>{clear();lock();tell("已锁定。");};
    toggle.onchange=()=>{
      try {localStorage.setItem(enabledKey,toggle.checked?"on":"off");enabled=toggle.checked;if(!enabled)lock();redraw();}
      catch {toggle.checked=enabled;tell("无法保存设置。");}
    };
    by("paperVaultDelete").onclick=()=>{
      if(!globalThis.confirm("删除此浏览器中保存的乘车人资料？此操作不能撤销。")) return;
      try {localStorage.removeItem(key); enabled=false;toggle.checked=false;clear();lock();localStorage.removeItem(enabledKey);tell("已删除本机密码本。");}
      catch {tell("未能完成删除，请检查浏览器存储。");}
    };
    globalThis.addEventListener("pagehide",()=>{clear();lock();});
    globalThis.addEventListener("storage",e=>{
      if(e.key===key || e.key===enabledKey || e.key===null) {
        clear();lock();
        try {enabled=!!localStorage.getItem(key) && localStorage.getItem(enabledKey)!=="off";} catch {enabled=false;}
        toggle.checked=enabled;tell("本机密码本已变更，请重新解锁。");
      }
    });
  }
  function forReceipt() {
    if(!enabled || !unlocked || !by("paperNamed")?.checked ||
      by("postcardPassenger")?.value.trim() || by("postcardIdNo")?.value.trim())return;
    return {name:unlocked.name,masked:PaperTicket.mask(unlocked.number,unlocked.document),document:unlocked.document};
  }
  /// One-line state for the postcard editor: what the ticket will print, without the full number.
  function summary() {
    let stored=false; try { stored=!!localStorage.getItem(key); } catch {}
    if(!by("paperNamed")?.checked) return {state:"off",text:"非实名票不印乘车人"};
    if(!stored) return {state:"empty",text:"还没有保存本人信息"};
    if(!enabled) return {state:"disabled",text:"未使用"};
    if(by("postcardPassenger")?.value.trim() || by("postcardIdNo")?.value.trim()) return {state:"manual",text:"本张已手填，手填优先"};
    if(!unlocked) return {state:"locked",text:"已锁定，输入口令后使用"};
    return {state:"ready",text:`${unlocked.name}　${PaperTicket.mask(unlocked.number,unlocked.document)}`};
  }
  globalThis.PaperVault=Object.freeze({setup,forReceipt,summary,unlock:value=>unlockWith(value)});
})();
