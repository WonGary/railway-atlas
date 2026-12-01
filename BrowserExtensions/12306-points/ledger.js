// Shared by the isolated content script and the offline fixtures. No network or storage.
(() => {
  'use strict';
  const headers = ['乘车日期','车次','发站','到站','席别','车厢号','座位号','积分项目','核对说明','来源页','本页行号',
    '流水积分','车票属性','票价（元）','计价依据','手填票价（元）','核对决定','人工备注','席位编码','座位说明','席位类型','原始席别',
    '乘车人归属','归属依据'];
  const categories = ['待定','全价票','学生票','其他'];
  const decisions = ['','保留','排除','待核对'];
  const adjustments = /改签|退票|退款|升席|升舱|席位升级|补差|差价|差额|手续费|过期|作废|冲正|冲销|撤销|奖励|赠送|补偿/u;
  const str = v => String(v ?? '').trim();
  const norm = v => str(v).normalize('NFKC');
  const owners = ['本人','非本人','待核对'];
  function nameKey(value) {
    const s = norm(value).replace(/\s+/gu,' ').toLowerCase();
    if (!/^[\p{L}\p{M}]+(?:[ ·.'’-][\p{L}\p{M}]+)*$/u.test(s) || (s.match(/\p{L}/gu) || []).length < 2 ||
      /某|隐藏|脱敏|不详|未显示|未提供|未知|暂无|匿名|^(?:本人|非本人|受让人|乘车人|旅客|乘客|null|undefined|none|na|x+)$/u.test(s) ||
      (/x/u.test(s) && /\p{Script=Han}/u.test(s))) return '';
    return s;
  }
  function matchOwner(passenger,self) {
    const p = nameKey(passenger), s = nameKey(self);
    return p && s ? p === s ? '本人' : '非本人' : '待核对';
  }
  const knownOwner = v => v === '本人' || v === '非本人';
  const oldMarkConflict = r => r.oldOwnerMark && knownOwner(r.ownerMatch) && knownOwner(r.ownerMark) && r.ownerMark !== r.ownerMatch;
  const owner = r => oldMarkConflict(r) ? '待核对' : r.ownerMark || r.ownerMatch || '待核对';
  const ownerBasis = r => oldMarkConflict(r) ? '旧标记与姓名不符' :
    r.ownerMark ? '手动' : knownOwner(r.ownerMatch) ? '姓名比对' : '未确认';
  function seatInfo(value,seatClass='') {
    const raw = str(value), s = norm(value).replace(/\s+/gu,'').replace(/^'/u,'');
    const level = {下:'1',中:'2',上:'3'}, names = {'1':'下','2':'中','3':'上'};
    const berth = (n,l) => ({code:String(n).padStart(3,'0')+level[l],label:`${n}号${l}铺`,kind:'卧铺'});
    let m = s.match(/^(\d{1,3})号?([上中下])铺?$/u);
    if (m && +m[1]) return berth(+m[1],m[2]);
    m = s.match(/^([上中下])铺(\d{1,3})号?$/u);
    if (m && +m[2]) return berth(+m[2],m[1]);
    m = s.match(/^([上中下])铺?$/u);
    if (m) return {code:'',label:m[1]+'铺',kind:'仅知铺别'};
    m = s.match(/^(\d{1,3})([a-zA-Z])号?$/u);
    if (m && +m[1]) return {code:String(+m[1]).padStart(3,'0')+m[2],label:`${+m[1]}${m[2]}`,
      kind:m[2] === m[2].toLowerCase() ? '卧代座' : '座位'};
    if (['无座','不对号入座'].includes(s)) return {code:'',label:s,kind:s};
    const sleeper = /卧|双软/u.test(seatClass) && !seatClass.includes('代');
    m = s.match(/^(\d{1,4})(号?)$/u);
    if (m && +m[1]) {
      if (sleeper && !m[2] && +m[1] >= 11 && names[m[1].at(-1)]) return berth(Math.floor(+m[1]/10),names[m[1].at(-1)]);
      if (!sleeper && seatClass && !seatClass.includes('卧') && m[1].length <= 3)
        return {code:'',label:`${+m[1]}号`,kind:'数字座号'};
    }
    return {code:'',label:raw,kind:raw ? '待核对' : ''};
  }
  const complete = r => !!(r.day && r.train && r.from && r.to && r.from !== r.to);
  const redeem = r => ['兑换车票','车票兑换','积分兑换车票'].includes(r.type);
  function category(value) {
    const v = str(value);
    if (!v || ['待定','未标记','未知'].includes(v)) return '待定';
    if (['学生','学生票','学生优惠票'].includes(v)) return '学生票';
    if (['全价','全价票','成人','成人票'].includes(v)) return '全价票';
    if (['其他','其它','儿童','儿童票','儿童优惠票','残疾军人票','残军票','军残票'].includes(v)) return '其他';
    return null;
  }
  function integer(value) {
    const s = norm(value).replace(/^[−–]/u, '-').replace(/^([+-])\s+/u, '$1');
    if (!/^[+-]?(?:\d+|\d{1,3}(?:,\d{3})+)$/u.test(s)) return null;
    const n = Number(s.replaceAll(',', ''));
    return Number.isSafeInteger(n) ? n : null;
  }
  // null = invalid; '' = no override. Accept zero without turning an empty field into zero.
  function manual(value) {
    const s = norm(value);
    if (!s) return '';
    if (!/^\d+(?:\.(?:0+|50*))?$/u.test(s) || !Number.isSafeInteger(Number(s) * 2)) return null;
    return Number(s).toFixed(1);
  }
  const manualAllowed = r => complete(r) && !r.adjustment && (r.type === '乘车积分' || redeem(r));
  const half = (n, divisor) => (Math.round(n / (divisor / 2)) / 2).toFixed(1);
  function fare(r, doublePoints = false) {
    const n = integer(r.rawPoints), attr = r.attr || '待定';
    const value = manual(r.manual);
    if (manualAllowed(r) && value !== '' && value !== null) return {amount:value, why:'手填票面价'};
    const blank = why => ({amount:'', why});
    if (r.adjustment || adjustments.test(r.type)) return blank('费用、退改或调整流水，不按整张票计价');
    if (r.type !== '乘车积分' && !redeem(r)) return blank('此积分项目不估价');
    if (!complete(r)) return blank('缺少车票详情，不估价');
    if (r.partCount !== 1) return blank('同一流水含多条或未识别的详情，不分摊积分');
    if (n === null) return blank('没有可识别的流水积分');
    if (redeem(r)) {
      if (n >= 0) return blank('兑换流水没有支出积分，不估价');
      return {amount:half(-n,100), why:'兑换支出绝对值 ÷ 100；非现金实付'};
    }
    if (n <= 0) return blank('乘车流水没有收入积分，不估价');
    if (!doublePoints) return blank('未启用个人双倍积分估价');
    if (attr === '全价票') return {amount:half(n,10), why:'个人双倍积分：全价票收入 ÷ 10'};
    if (attr === '学生票') return {amount:half(n,5), why:'个人双倍积分：学生票收入 ÷ 5'};
    return blank(attr === '其他' ? '未设此票种的换算规则' :
      `票种待定：全价 ${half(n,10)} 元 / 学生 ${half(n,5)} 元`);
  }
  const pending = r => r.decision !== '排除' && owner(r) !== '非本人' &&
    (owner(r) !== '本人' || !complete(r) || r.decision === '待核对' ||
      (r.decision !== '保留' && (redeem(r) || !!r.review)));
  const candidate = r => owner(r) === '本人' && (r.type === '乘车积分' || redeem(r)) &&
    !r.adjustment && r.decision !== '排除' && !pending(r);
  function cell(value) {
    let s = String(value ?? '');
    if (typeof value !== 'number' && /^\s*[=+\-@\t\r]/u.test(s)) s = "'" + s;
    return '"' + s.replaceAll('"','""') + '"';
  }
  function csv(records, doublePoints = false) {
    const rows = records.map(r => {
      const f = fare(r,doublePoints), n = integer(r.rawPoints);
      // One ledger amount even when the website shows several tickets for that transaction.
      const raw = r.partIndex > 0 ? '' : n ?? r.rawPoints;
      const kind = r.userKind || r.kind, p = seatInfo(r.seat,kind);
      return [r.day,r.train,r.from,r.to,kind,r.coach,r.seat,r.type,r.review,r.page,r.pos,
        raw,r.attr || '待定',f.amount,f.why,r.manual,r.decision,r.note,p.code,p.label,p.kind,r.kind,owner(r),ownerBasis(r)];
    });
    return [headers,...rows].map(row => row.map(cell).join(',')).join('\r\n') + '\r\n';
  }
  // Public web and older native versions read the English route columns and note.
  // Native versions with ticket fields also accept the Chinese columns.
  function passportCSV(records, doublePoints = false) {
    const cols = ['date','train','from','to','departure','status','note','source',
      '席别','车厢号','座位号','席位编码','车票属性','票价（元）','计价依据','积分项目','乘车人归属','归属依据'];
    const rows = records.filter(candidate).map(r => {
      const kind = r.userKind || r.kind || '', seat = r.seat || '', parsed = seatInfo(seat,kind);
      const f = fare(r,doublePoints), attr = r.attr || '待定';
      const note = [r.type,kind,r.coach && `${r.coach}车`,seat && `席位 ${seat}`,attr !== '待定' && attr,
        f.amount && `${f.amount} 元（${f.why}）`,r.note].filter(Boolean).join('；');
      return [r.day,r.train,r.from,r.to,'','needsReview',note,'import',kind,r.coach,seat,parsed.code,attr,f.amount,f.why,r.type,owner(r),ownerBasis(r)];
    });
    return [cols,...rows].map(row => row.map(cell).join(',')).join('\r\n') + '\r\n';
  }
  // Quoted fields, embedded line breaks, BOM, and CRLF/LF. Report malformed input instead
  // of shifting a seat or a decision into the next column.
  function parseCSV(text) {
    const s = text.replace(/^\uFEFF/u,'');
    const rows = [];
    let row = [], value = '', quoted = false, closed = false;
    const endCell = () => { row.push(value); value = ''; closed = false; };
    const endRow = () => { endCell(); if (row.some(v => v !== '')) rows.push(row); row = []; };
    for (let i = 0; i < s.length; i++) {
      const c = s[i];
      if (quoted) {
        if (c !== '"') value += c;
        else if (s[i+1] === '"') { value += '"'; i++; }
        else { quoted = false; closed = true; }
      } else if (c === ',') endCell();
      else if (c === '\n' || c === '\r') { if (c === '\r' && s[i+1] === '\n') i++; endRow(); }
      else if (!closed && c === '"' && !value) quoted = true;
      else if (closed || c === '"') throw Error('CSV 引号或分隔符不正确，请用 UTF-8 逗号分隔 CSV。');
      else value += c;
    }
    if (quoted) throw Error('CSV 有未闭合的引号。');
    if (row.length || value || closed) endRow();
    return rows;
  }
  const keyFields = ['乘车日期','车次','发站','到站','席别','车厢号','积分项目'];
  function key(day, train, from, to, kind, coach, type) {
    const d = norm(day).match(/^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$/u);
    const v = [norm(train).toUpperCase(),str(from),str(to),str(kind),
      norm(coach).replace(/^0+(?=\d+$)/u,''), str(type)];
    return d && v.every(Boolean) && v[1] !== v[2] ?
      JSON.stringify([`${d[1]}-${d[2].padStart(2,'0')}-${d[3].padStart(2,'0')}`,...v]) : '';
  }
  function merge(records, text) {
    const [head, ...old] = parseCSV(text);
    const cols = head?.map(str) || [];
    if (!keyFields.every(k => cols.includes(k)) || new Set(cols).size !== cols.length)
      throw Error('缺少匹配用的表头或列名重复。请选择积分助手导出的 UTF-8 CSV。');
    if (old.some(row => row.length !== cols.length)) throw Error('有行的列数与表头不同，未带回任何内容。');
    const get = (row,k) => str(row[cols.indexOf(k)]);
    const oldKey = (row,matchClass=true) => key(...keyFields.map(k => k !== '席别' ? get(row,k) :
      matchClass ? get(row,'原始席别') || get(row,k) : '*'));
    const newIndex = new Map(), counts = new Map(), noClass = new Map(), oldNoClass = new Map();
    const insert = (map,k,r) => { if (!map.has(k)) map.set(k,[]); map.get(k).push(r); };
    for (const r of records) {
      const k = key(r.day,r.train,r.from,r.to,r.kind,r.coach,r.type);
      insert(newIndex,k,r); insert(noClass,key(r.day,r.train,r.from,r.to,'*',r.coach,r.type),r);
    }
    for (const row of old) {
      const k = oldKey(row), broad = oldKey(row,false); counts.set(k,(counts.get(k) || 0) + 1);
      oldNoClass.set(broad,(oldNoClass.get(broad) || 0) + 1);
    }
    const result = {rows:0,fields:0,same:0,issues:[]};
    old.forEach((row,i) => {
      const attrText = get(row,'车票属性'), attr = category(attrText);
      const seat = get(row,'座位号') || get(row,'席位编码'), priceText = get(row,'手填票价（元）');
      const kind = get(row,'席别'), sourceKind = get(row,'原始席别');
      const oldReview = get(row,'核对说明');
      const oldOwner = get(row,'乘车人归属'), ownerMark = get(row,'归属依据') === '手动' ? oldOwner : '';
      const decision = get(row,'核对决定') || (decisions.includes(oldReview) ? oldReview : '');
      // In legacy sheets people sometimes wrote their own notes in the only note column.
      const legacyNote = !cols.includes('人工备注') && !decisions.includes(oldReview) ?
        oldReview.split('；').filter(t => t && !['该流水需核对','同一流水有多条详情','详情未取得，用户标记待核对'].includes(t)).join('；') : '';
      const note = get(row,'人工备注') || legacyNote;
      if (!seat && attr === '待定' && !priceText && !decision && !note && !ownerMark && (!sourceKind || sourceKind === kind)) return;
      const issue = reason => result.issues.push(`旧表第 ${i+2} 行：${reason}`);
      const k = oldKey(row), issueCount = result.issues.length;
      let matches = newIndex.get(k);
      if (k && !matches?.length && !sourceKind) {
        const broad = oldKey(row,false), found = noClass.get(broad);
        if (found?.length === 1 && oldNoClass.get(broad) === 1) {
          const allowed = {'硬卧代硬座':['硬座','硬卧'],'软卧代软座':['软座','软卧'],
            '二等卧':['动卧','二等双软','二等座'],'二等双软':['二等卧','动卧']};
          if (allowed[kind]?.includes(found[0].kind)) matches = found;
        }
      }
      if (!k || !matches?.length) { issue('区间、席别或车厢等未匹配'); return; }
      if (counts.get(k) !== 1 || matches.length !== 1) { issue('有多个可能的匹配'); return; }
      const r = matches[0];
      if (knownOwner(oldOwner) && knownOwner(owner(r)) && oldOwner !== owner(r)) {
        issue('乘车人归属不同，整行未合并'); return;
      }
      let changed = 0;
      const set = (prop,v,label,empty = '') => {
        if (!v || v === empty || r[prop] === v) return;
        if (r[prop] && r[prop] !== empty) { issue(`${label}与当前值不同，保留当前值`); return; }
        r[prop] = v; changed++; result.fields++;
      };
      set('seat',seat,'座位号');
      if (kind && kind !== r.kind) set('userKind',kind,'席别');
      if (attr === null) issue('车票属性未识别'); else set('attr',attr,'车票属性','待定');
      if (decisions.includes(decision)) set('decision',decision,'核对决定'); else issue('核对决定未识别');
      if (ownerMark) {
        if (!owners.includes(ownerMark)) issue('乘车人归属未识别');
        else if (!r.ownerMark) { set('ownerMark',ownerMark,'乘车人归属'); r.oldOwnerMark = true; }
        else set('ownerMark',ownerMark,'乘车人归属');
      }
      if (priceText) {
        const price = manual(priceText);
        if (price === null || !manualAllowed(r)) issue('手填票价无效或此项不是可填价的车票');
        else set('manual',price,'手填票价');
      }
      set('note',note,'人工备注');
      if (changed) result.rows++;
      else if (result.issues.length === issueCount) result.same++;
    });
    return result;
  }
  globalThis.RailwayPassportPoints = Object.freeze({headers,categories,decisions,adjustments,category,owners,matchOwner,owner,ownerBasis,
    complete,redeem,integer,manual,manualAllowed,seatInfo,fare,pending,candidate,csv,passportCSV,merge});
})();
