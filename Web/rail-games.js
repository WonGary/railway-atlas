/* Load as a classic script after app.js. Only the detective opens an extra asset. */
(() => {
  "use strict";
  const DAY = 86400000;
  const SHANGHAI = 8 * 3600000;
  const civilDay = (time = Date.now()) => new Date(time + SHANGHAI).toISOString().slice(0, 10);
  const shiftDay = (date, delta) => new Date(Date.parse(date + "T00:00Z") + delta * DAY).toISOString().slice(0, 10);
  const iso = compact => `${compact.slice(0, 4)}-${compact.slice(4, 6)}-${compact.slice(6)}`;
  const pick = (array, random) => array[Math.floor(random() * array.length)];
  const ordered = (a, b) => a < b ? -1 : a > b ? 1 : 0;
  const same = (a, b) => a.length === b.length && a.every((value, i) => value === b[i]);
  const minute = value => Number.isSafeInteger(value) && value >= 0;

  function shuffled(array, random = Math.random) {
    const copy = array.slice();
    for (let i = copy.length - 1; i > 0; i--) {
      const j = Math.floor(random() * (i + 1));
      [copy[i], copy[j]] = [copy[j], copy[i]];
    }
    return copy;
  }

  function dailyRandom(key) {
    let seed = 2166136261;
    for (const ch of key) seed = Math.imul(seed ^ ch.charCodeAt(0), 16777619);
    return () => {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
      return seed / 4294967296;
    };
  }

  function clock(value, originDay = 0) {
    const days = Math.floor(value / 1440) - originDay;
    const hh = String(Math.floor(value / 60) % 24).padStart(2, "0");
    const mm = String(value % 60).padStart(2, "0");
    return `${days ? `+${days}日 ` : ""}${hh}:${mm}`;
  }

  function catalog(data) {
    if (!data?.trains?.length || !data.calendars?.length || !data.names?.length) throw Error("全国时刻快照尚未载入。");
    const calendars = data.calendars.map(list => new Set(list));
    const days = [...new Set(data.calendars.flat())].sort().map(iso);
    const byTrip = new Map();
    for (const [train, calendar, stops, trip] of data.trains) {
      if (!trip || !calendars[calendar]?.size || stops.length < 2) continue;
      // Use only sequences whose advertised times are sufficient to grade an answer.
      if (!stops.every(([id, arr, dep], i) => data.names[id] &&
        (!i || (minute(arr) && arr >= stops[i - 1][2])) &&
        (i === stops.length - 1 || (minute(dep) && (!i || dep >= arr))))) continue;
      byTrip.set(trip, {train, trip, stops, calendar});
    }
    const rows = [...byTrip.values()].sort((a, b) => ordered(a.trip, b.trip));
    if (!rows.length || !days.length) throw Error("快照里没有可用的时刻。");
    const name = (row, i) => data.names[row.stops[i][0]];
    const runs = (row, date) => calendars[row.calendar].has(date.replaceAll("-", ""));
    function serviceDay(day) {
      const after = days.findIndex(date => date >= day);
      if (after < 0) return days.at(-1);
      if (after === 0 || days[after] === day) return days[after];
      return Date.parse(days[after]) - Date.parse(day) < Date.parse(day) - Date.parse(days[after - 1])
        ? days[after] : days[after - 1];
    }
    // A station index is useful only for the blind box. Build it on its first draw.
    let departures;
    function at(station) {
      if (!departures) {
        departures = new Map();
        for (const row of rows) for (let i = 0; i + 1 < row.stops.length; i++) {
          const key = name(row, i);
          if (!departures.has(key)) departures.set(key, []);
          departures.get(key).push([row, i]);
        }
      }
      return departures.get(station) || [];
    }
    return {edition: data.edition, days, names: data.names, coordinates:data.coordinates, rows, byTrip, name, runs, serviceDay, at};
  }

  function blindTrip(db, station, date, budget, random = Math.random) {
    if (!/^\d{4}-\d\d-\d\d$/.test(date) || !minute(budget) || !budget) return null;
    const matches = [];
    const originDates = new Map();
    for (const [row, from] of db.at(station.trim())) {
      const dep = row.stops[from][2], offset = Math.floor(dep / 1440);
      if (!originDates.has(offset)) originDates.set(offset, shiftDay(date, -offset));
      const origin = originDates.get(offset);
      if (!db.runs(row, origin)) continue;
      const ends = [];
      for (let i = from + 1; i < row.stops.length; i++) {
        const elapsed = row.stops[i][1] - dep;
        if (elapsed > budget) break;
        if (elapsed > 0) ends.push(i);
      }
      if (ends.length) matches.push({row, from, origin, ends});
    }
    if (!matches.length) return null;
    const {row, from, origin, ends} = pick(matches, random);
    return {row, origin, from, to: pick(ends, random)};
  }

  function makePuzzle(db, date, random = Math.random, size = 6, previous = "") {
    const rows = db.rows.filter(row => row.stops.length >= (size===6 ? 4 : size) && db.runs(row, date) && row.trip !== previous);
    for (const row of shuffled(rows, random)) {
      const length = Math.min(size, row.stops.length);
      const from = Math.floor(random() * (row.stops.length - length + 1));
      const answer = row.stops.slice(from, from + length).map(call => db.names[call[0]]);
      if (new Set(answer).size !== length) continue;
      const pieces = shuffled(answer, random);
      if (same(pieces, answer)) [pieces[0], pieces[1]] = [pieces[1], pieces[0]];
      return {row, origin: date, from, to: from + length - 1, answer, pieces};
    }
    throw Error("这一天没有足够的连续停站可以拼图。");
  }

  function dailyTask(db, day, round=0) {
    const origin = db.serviceDay(day);
    const random = dailyRandom("rail-games/timetable/1/" + day + (round ? "/"+round : ""));
    const pool = db.rows.filter(item => db.runs(item, origin) && item.stops.at(-1)[1] > item.stops[0][2]);
    const preferred = round===1 ? pool.filter(item=>item.stops.slice(1,-1).some(s=>s[2]>s[1]))
      : round===2 ? pool.filter(item=>item.stops.at(-1)[1]>=1440)
      : round===3 ? pool.filter(item=>item.stops.length>=6) : pool;
    const row = pick(preferred.length ? preferred : pool, random);
    if (!row) throw Error("这个服务日期没有可出题的车次。");
    const stops = row.stops, dwell = [];
    for (let i = 1; i < stops.length - 1; i++) if (stops[i][2] > stops[i][1]) dwell.push(i);
    const atStation = dwell.length > 0 && (round===1 || (!round && random() < 0.4));
    let from, to, answer;
    if (round===2 || round===4) {
      from=0; to=stops.length-1; answer=stops[to][1]-stops[0][2];
      if (round===4) answer-=dwell.reduce((sum,i)=>sum+stops[i][2]-stops[i][1],0);
    } else if (round===3 && stops.length>=3) {
      from=0; to=stops.length-1; answer=Math.max(0,...dwell.map(i=>stops[i][2]-stops[i][1]));
    } else if (atStation) {
      from = pick(dwell, random);
      to = from + 1;
      answer = stops[from][2] - stops[from][1];
    } else {
      const starts = stops.slice(0, -1).map((_, i) => i).filter(i => stops.at(-1)[1] > stops[i][2]);
      from = pick(starts, random);
      const ends = stops.map((_, i) => i).filter(i => i > from && stops[i][1] > stops[from][2]);
      to = pick(ends, random);
      answer = stops[to][1] - stops[from][2];
    }
    const kind = round===4 ? "moving" : round===3 && stops.length>=3 ? "longest" : atStation ? "dwell" : "ride";
    const key = [day, db.edition, row.trip, origin, kind, from, to, answer].join("/");
    return {day, origin, row, kind, from, to, answer, key};
  }

  function gradeMinutes(task, input) {
    const text = String(input).trim();
    return /^\d+$/.test(text) && Number.isSafeInteger(Number(text)) && Number(text) === task.answer;
  }

  function detectiveDeck(db, pack) {
    if (pack.edition !== db.edition) throw Error("题图和时刻快照的版本不同。请更新网页后重试。");
    const deck = [];
    for (const [trip, pixels] of pack.outlines) {
      const row = db.byTrip.get(trip);
      if (!row || !db.runs(row, pack.date) || row.stops.length < 3) continue;
      const bytes = atob(pixels);
      if (bytes.length < 6 || bytes.length % 2) continue;
      const points = [];
      for (let i = 0; i < bytes.length; i += 2) points.push([bytes.charCodeAt(i), bytes.charCodeAt(i + 1)]);
      const last = row.stops.length - 1;
      const label = `${db.name(row, 0)} → ${db.name(row, last)}`;
      if (!deck.some(card => card.label === label)) deck.push({row, origin: pack.date, from: 0, to: last, label, points});
    }
    if (deck.length < 4) throw Error("可用的路形不足四条，请更新题图。");
    return deck;
  }

  function stationDeck(db, day) {
    const deck=[], used=new Set(), origin=db.serviceDay(day);
    if (!db.coordinates) return deck;
    for (const row of db.rows) {
      if (row.stops.length<4 || !db.runs(row,origin)) continue;
      const to=row.stops.length-1, label=db.name(row,0)+" → "+db.name(row,to);
      if (used.has(label) || db.name(row,0)===db.name(row,to)) continue;
      const stops=row.stops.map(([id])=>db.coordinates[id]);
      if (stops.some(p=>!p || p[0]<10 || p[0]>60 || p[1]<65 || p[1]>145)) continue;
      const lat=stops.map(p=>p[0]),lon=stops.map(p=>p[1]);
      const west=Math.min(...lon),east=Math.max(...lon),north=Math.max(...lat),south=Math.min(...lat);
      const aspect=Math.cos((north+south)*Math.PI/360);
      const scale=Math.min(212/Math.max(.01,(east-west)*aspect),122/Math.max(.01,north-south));
      const points=stops.map(([y,x])=>[120+(x-(west+east)/2)*scale*aspect,75-(y-(south+north)/2)*scale]);
      deck.push({row,origin,from:0,to,label,points,schematic:true});
      used.add(label);
    }
    return deck;
  }

  function detectiveRound(db, deck, previous, random = Math.random, hard=false, used=new Set()) {
    const card = pick(deck.filter(item => item.label!==previous?.label && !used.has(item.label)), random);
    const available = shuffled(deck.filter(item => item.label !== card.label), random);
    if(hard) {
      const distance = item => Math.abs(item.to-card.to) + (item.row.train[0]===card.row.train[0]?0:6)
        - (db.name(item.row,0)===db.name(card.row,0) || db.name(item.row,item.to)===db.name(card.row,card.to) ? 12:0);
      available.sort((a,b)=>distance(a)-distance(b));
    }
    const others=available.slice(0,hard?5:3);
    const {row, to} = card;
    return {card, choices: shuffled([card, ...others], random).map(item => item.label), clues: [
      `全程有 ${to + 1} 个停站，含始发站和终到站。`,
      `列车从始发到终到共用 ${row.stops[to][1] - row.stops[0][2]} 分钟。`,
      `途中停靠${db.name(row, Math.floor(to / 2))}站。`
    ]};
  }

  if (typeof module === "object" && module.exports) {
    module.exports = {dispatchMission,civilDay, clock, catalog, blindTrip, makePuzzle, dailyTask, gradeMinutes, detectiveDeck, detectiveRound, stationDeck};
  }
  if (typeof document === "undefined") return;

  function el(tag, text, className) {
    const node = document.createElement(tag);
    if (text !== undefined) node.textContent = text;
    if (className) node.className = className;
    return node;
  }
  function button(text, action, className = "text-button") {
    const node = el("button", text, className);
    node.type = "button";
    node.addEventListener("click", action);
    return node;
  }
  const note = text => el("p", text, "panel-note");
  function status(text = "") {
    const node = note(text);
    node.setAttribute("role", "status");
    return node;
  }
  function labelled(text, input) {
    const label = el("label", text);
    label.append(input);
    return label;
  }
  function submit(text) {
    const b = el("button", text, "primary-button");
    b.type = "submit";
    return b;
  }

  // Use the same dated route resolver, map, stop range and player as the station board.
  function journeyButton(db, trip) {
    const box = el("div", undefined, "local-form"), feedback = status();
    const action = button("在主地图沿线旅行", async () => {
      const {row, origin, from, to} = trip;
      action.disabled = true;
      feedback.textContent = "正在读取这段径路…";
      try {
        if (globalThis.RailGameHost) {
          await RailGameHost.travel({train: row.train, trip: row.trip, origin, from, to,
            first: db.name(row, from), last: db.name(row, to), departure: row.stops[from][2], arrival: row.stops[to][1]});
          feedback.textContent = "已在主地图打开。";
          return;
        }
        const route = await RailPaths.find({train: row.train, date: origin, trip: row.trip});
        if (route.stops.length !== row.stops.length || !route.stops.every((stop, i) => stop.name === db.name(row, i)))
          throw Error("径路的站序和本题不一致。");
        const missing = RailPaths.gapsFor(route.stops.slice(from, to + 1), route.legs.slice(from, to));
        if (missing.length) throw Error("这个区间还缺少径路：" + missing.join("、"));
        if (!action.isConnected || action.closest("[hidden], .workspace-closed")) return;
        displayTimetableJourney(route);
        if (from || to !== route.stops.length - 1) selectRoute(route.id, {from, to});
        feedback.textContent = "";
      } catch (error) {
        feedback.textContent = `暂时无法回放。${error.message}`;
      } finally {
        action.disabled = false;
        if (feedback.textContent.startsWith("正在")) feedback.textContent = "";
      }
    });
    box.append(action, feedback);
    return box;
  }

  function blindPage(panel, db) {
    const form = el("form", undefined, "local-form"), station = el("input"), date = el("input"), limit = el("input");
    station.type = "search";
    station.required = true;
    station.value = db.names.includes("北京西") ? "北京西" : db.name(db.rows[0], 0);
    station.setAttribute("list", "rail-games-stations");
    const suggestions = el("datalist");
    suggestions.id = "rail-games-stations";
    function suggest() {
      const key = station.value.trim();
      suggestions.replaceChildren(...db.names.filter(name => name.startsWith(key)).slice(0, 28).map(name => new Option(name)));
    }
    station.addEventListener("input", suggest);
    date.type = "date"; date.required = true; date.value = db.serviceDay(civilDay());
    limit.type = "number"; limit.required = true; limit.min = "1"; limit.step = "1"; limit.value = "180";
    form.append(labelled("上车站", station), suggestions, labelled("上车日期", date), labelled("最多乘车（分钟）", limit), submit("抽一段行程"));
    const result = el("div", undefined, "local-form");
    panel.append(note(`从所选站上车，逐站揭晓目的地。快照收录的始发日期为 ${db.days[0]} 至 ${db.days.at(-1)}。`), form, result);
    form.addEventListener("input", () => result.replaceChildren());
    form.addEventListener("submit", event => {
      event.preventDefault();
      result.replaceChildren();
      const trip = blindTrip(db, station.value, date.value, Number(limit.value));
      if (!trip) {
        result.append(status("没有符合条件的区间。请核对站名、上车日期，或放宽乘车时长。"));
        return;
      }
      const {row, from, to} = trip;
      const boardingDay = Math.floor(row.stops[from][2] / 1440);
      const list = el("ol"), message = status();
      let revealed = from;
      list.append(el("li", `${db.name(row, from)}　${clock(row.stops[from][2], boardingDay)} 开`));
      const next = button("揭晓下一站", () => {
        revealed++;
        const call = row.stops[revealed], name = db.name(row, revealed);
        const dep = revealed < to ? ` / ${clock(call[2], boardingDay)} 开` : "";
        list.append(el("li", `${name}　${clock(call[1], boardingDay)} 到${dep}`));
        message.textContent = `第 ${revealed - from + 1} 站，${name}。`;
        if (revealed === to) {
          next.remove();
          message.textContent = `到站了！${row.train} 次，${db.name(row, from)} → ${name}，共 ${call[1] - row.stops[from][2]} 分钟。`;
          result.append(note(`列车始发日 ${trip.origin} · 上车日 ${date.value}`), journeyButton(db, trip));
        }
      }, "primary-button");
      result.append(list, next, message);
    });
  }

  function drawOutline(canvas, points, schematic=false) {
    const ctx = canvas.getContext("2d");
    ctx.save();
    ctx.scale(canvas.width / 240, canvas.height / 150);
    ctx.fillStyle = "#142b33"; ctx.fillRect(0, 0, 240, 150);
    ctx.strokeStyle = "#274149"; ctx.lineWidth = 0.5;
    ctx.beginPath();
    for (let x=0; x<240; x+=20) {ctx.moveTo(x,0);ctx.lineTo(x,150);}
    for (let y=0; y<150; y+=20) {ctx.moveTo(0,y);ctx.lineTo(240,y);}
    ctx.stroke();
    ctx.strokeStyle = "#f2d482"; ctx.lineWidth = 2.5; ctx.lineJoin = ctx.lineCap = "round";
    ctx.beginPath();
    points.forEach(([x, y], i) => i ? ctx.lineTo(x, y) : ctx.moveTo(x, y));
    ctx.stroke();
    if (schematic) {
      ctx.fillStyle="#142b33";ctx.strokeStyle="#ffdc8d";ctx.lineWidth=1.4;
      for(const [x,y] of points.slice(1,-1)){ctx.beginPath();ctx.arc(x,y,2,0,2*Math.PI);ctx.fill();ctx.stroke();}
    }
    ctx.fillStyle = "#fff4d0";
    ctx.beginPath(); ctx.arc(...points[0], 4, 0, 2 * Math.PI); ctx.fill();
    const [x, y] = points.at(-1);
    ctx.fillRect(x - 3.5, y - 3.5, 7, 7);
    ctx.restore();
  }

  function detectivePage(panel, db) {
    const mode=el("select"), line=el("div",undefined,"play-tools"), score=note(""), header=note("");
    mode.setAttribute("aria-label","侦探模式");
    mode.add(new Option("实轨路形","track"));
    mode.add(new Option("全国停站示意","stations"));
    mode.add(new Option("六选一挑战","challenge"));
    line.append(mode,score);
    const content = el("div", undefined, "local-form");
    panel.append(line,header, content);
    let deck, previous, turns=0, streak=0, points=0, request=0, used=new Set();
    async function load() {
      const version=++request;
      used.clear();
      content.replaceChildren(status("正在读取路形…"));
      if (mode.value !== "track") {
        deck=stationDeck(db,civilDay());
        if (deck.length<6) {content.replaceChildren(status("这期停站示意题不足，换一份时刻资料试试。"));return;}
        deal(); return;
      }
      try {
        let pack = globalThis.RailGameHost?.outlines;
        if (!pack) {
          const response = await fetch(new URL("games/outlines.json", document.baseURI),{cache:"no-cache"});
          if (!response.ok) throw Error(`题图读取失败（${response.status}）。`);
          pack = await response.json();
        }
        if(version!==request)return;
        deck = detectiveDeck(db, pack);
        deal();
      } catch (error) {
        if(version!==request)return;
        mode.value="stations"; await load();
        header.append(" · 实轨题图暂缺",button("重新读取题图",()=>{mode.value="track";void load();}));
      }
    }
    mode.onchange=()=>{streak=0;previous=null;void load()};
    function deal() {
      const hard=mode.value==="challenge";
      const fullDeck=deck;
      if (used.size>=fullDeck.length) used.clear();
      const {card, choices, clues} = detectiveRound(db, fullDeck, previous,Math.random,hard,used);
      previous = card;
      used.add(card.label);
      header.textContent=(card.schematic ? "停站示意" : "实轨路形")+" · "+deck.length+" 条 · 圆点始发，方块终到";
      const tally=()=>{score.textContent=turns+" 题 · "+points+" 分 · 连对 "+streak+" 题";};
      tally();
      const canvas = el("canvas", undefined, "quiz-canvas");
      canvas.width = 480; canvas.height = 300;
      canvas.setAttribute("role", "img"); canvas.setAttribute("aria-label", "本题的铁路线形");
      drawOutline(canvas, card.points,card.schematic);
      const list = el("ol"), actions = el("div", undefined, "quiz-choices"), message = status();
      list.hidden = true;
      let hints = 0, mistakes = 0, solved=false;
      const hint = button("给我一条线索", () => {
        list.hidden = false;
        list.append(el("li", clues[hints++]));
        hint.disabled = hints === clues.length;
        message.textContent = clues[hints - 1];
      });
      const controls = choices.map(label => {
        const choice = button(label, () => {
          choice.disabled = true;
          if (label !== card.label) {
            mistakes++; streak=0; tally();
            choice.classList.add("incorrect");
            message.textContent = "这条路形对不上。可以看下一条线索，再选一次。";
            return;
          }
          choice.classList.add("correct");
          solved=true;turns++;streak=mistakes?0:streak+1;
          const gained=Math.max(1,(hard?16:10)-hints*2-mistakes*3);
          points+=gained; tally();
          controls.forEach(b => { b.disabled = true; });
          hint.disabled = true;
          message.textContent = `猜中了！${card.row.train} 次，${label}。你用了 ${hints} 条线索。`;
          content.append(note("本题 +"+gained+" 分 · "+card.row.stops.map((_,i)=>db.name(card.row,i)).join(" → ")),
            note(`始发日 ${card.origin} · China Railway GTFS / © OpenStreetMap contributors`), journeyButton(db, card));
        }, "quiz-choice");
        return choice;
      });
      actions.append(...controls);
      const tools=el("div",undefined,"play-tools");
      tools.append(hint,button("换条线路",()=>{if(!solved)streak=0;deal();}));
      content.replaceChildren(canvas,actions,tools,list,message);
    }
    void load();
  }

  function saveCard(game) {
    const canvas = el("canvas");
    canvas.width = 720; canvas.height = 295 + game.answer.length * 48;
    const ctx = canvas.getContext("2d");
    ctx.fillStyle = "#17343b"; ctx.fillRect(0, 0, canvas.width, canvas.height);
    ctx.fillStyle = "#e6c784"; ctx.fillRect(0, 0, 12, canvas.height);
    ctx.font = "24px sans-serif"; ctx.fillText("铁道漫游  /  站序拼图完成卡", 44, 62);
    ctx.fillStyle = "#f9f5e7"; ctx.font = "bold 44px sans-serif"; ctx.fillText(game.row.train, 44, 130);
    ctx.font = "24px sans-serif"; ctx.fillText(`列车始发日 ${game.origin}`, 44, 175);
    game.answer.forEach((name, i) => {
      const call = game.row.stops[game.from + i], last = i === game.answer.length - 1;
      ctx.fillText(`${String(i + 1).padStart(2, "0")}    ${name}`, 44, 240 + i * 48, 405);
      ctx.fillText(`${clock(last ? call[1] : call[2])} ${last ? "到" : "开"}`, 475, 240 + i * 48);
    });
    const name = `铁路拼图-${game.row.train}-${game.origin}.png`, image = canvas.toDataURL("image/png");
    if (globalThis.RailGameHost) return RailGameHost.saveCard({name, png: image.slice(image.indexOf(",") + 1)});
    const link = el("a"); link.download = name; link.href = image;
    link.click();
  }

  function puzzlePage(panel, db) {
    const body = el("div", undefined, "local-form");
    const difficulty = el("select"), score=note(""), header=el("div",undefined,"play-tools");
    difficulty.setAttribute("aria-label","拼图难度");
    for(const [size,label] of [[4,"入门 · 4 站"],[6,"标准 · 4 至 6 站"],[9,"进阶 · 9 站"],[12,"长线 · 12 站"]])
      difficulty.add(new Option(label,String(size)));
    difficulty.value="6";
    let completed=0,total=0,last="";
    header.append(difficulty,score);panel.append(header,body);
    difficulty.onchange=deal;
    function deal() {
      let game;
      try {game = makePuzzle(db, db.serviceDay(civilDay()),Math.random,Number(difficulty.value),last);}
      catch (e) {body.replaceChildren(status(e.message));return;}
      last=game.row.trip;
      let hints=0,mistakes=0;
      const updateScore=()=>score.textContent=completed+" 段 · "+total+" 分";
      updateScore();
      const {row, answer, pieces} = game;
      const chosen = [], bank = el("div", undefined, "quiz-choices"), list = el("ol"), message = status();
      const help = el("h3",answer[0]+" → "+answer.at(-1));
      const progress=el("progress");progress.max=answer.length;
      progress.setAttribute("aria-label","拼图进度");
      list.className="puzzle-strip";
      const firstWrong=()=>chosen.findIndex((v,i)=>v!==answer[i]);
      const hint=button("提示下一站",()=>{
        const wrong=firstWrong(), i=wrong<0?chosen.length:wrong;
        if(i>=answer.length)return;
        hints++;
        chosen.splice(i,chosen.length-i,answer[i]); refresh();
        message.textContent="第 "+(i+1)+" 站是"+answer[i]+"，已用 "+hints+" 次提示。";
      });
      const undo = button("撤回一站", () => { chosen.pop(); refresh(); message.textContent = ""; });
      const check = button("核对站序", () => {
        if (!same(chosen, answer)) {
          const i=firstWrong();mistakes++;
          list.children[i]?.classList.add("misplaced");
          message.textContent = "站序没对上。第 "+(i+1)+" 站开始有误。";
          return;
        }
        const gained=Math.max(0,answer.length*2-mistakes*2-hints*2);
        completed++;total+=gained;updateScore();
        const card = el("article", undefined, "history-event");
        card.append(el("h3", "铁路拼图完成卡"), el("p", `${row.train} 次 · 始发日 ${game.origin}`), el("p", answer.join(" → ")));
        card.append(note("本段 +"+gained+" 分 · 提示 "+hints+" 次 · 纠错 "+mistakes+" 次"));
        const saved = status();
        body.replaceChildren(card, button("保存完成卡 PNG", async () => {
          try { await saveCard(game); } catch (error) { saved.textContent = `完成卡未保存。${error.message}`; }
        }), saved, journeyButton(db, game), button("再拼一段", deal));
      }, "primary-button");
      const tiles = pieces.map(name => button(name, () => {
        chosen.push(name); refresh(); message.textContent = `已选 ${chosen.length} / ${answer.length} 站。`;
      }, "quiz-choice"));
      bank.append(...tiles);
      function refresh() {
        progress.value=chosen.length;
        tiles.forEach((tile, i) => { tile.disabled = chosen.includes(pieces[i]); });
        list.replaceChildren(...answer.map((_, i) => {
          const name=chosen[i];
          const item = el("li");
          if(!name) {item.textContent=String(i+1).padStart(2,"0");return item;}
          const take = button(name, () => { chosen.splice(i, 1); refresh(); message.textContent = `已取回${name}。`; });
          take.draggable=true;
          take.ondragstart=e=>e.dataTransfer.setData("text/plain",String(i));
          item.ondragover=e=>e.preventDefault();
          item.ondrop=e=>{
            e.preventDefault();
            const j=Number(e.dataTransfer.getData("text/plain"));
            if(Number.isInteger(j)&&j>=0&&j<chosen.length){chosen.splice(i,0,chosen.splice(j,1)[0]);refresh();}
          };
          take.setAttribute("aria-label", `取回${name}`); item.append(take);
          return item;
        }));
        undo.disabled = !chosen.length;
        check.disabled = chosen.length !== answer.length;
        hint.disabled = same(chosen,answer);
      }
      refresh();
      const actions=el("div",undefined,"play-tools");
      actions.append(undo,hint,button("换一段拼图",deal),check);
      body.replaceChildren(help,note(row.train+" 次 · "+game.origin+" 始发 · "+answer.length+" 站"), progress,list,bank,actions,message);
    }
    deal();
  }

  // Only compare the displayed services. All times are offsets from the same origin midnight.
  function dispatchMission(db,day,round=0) {
    const days=db.days.slice().sort((a,b)=>Math.abs(Date.parse(a)-Date.parse(day))-Math.abs(Date.parse(b)-Date.parse(day)));
    for(const serviceDate of days.slice(0,8)){
      const result=missionForDate(db,day,round,serviceDate);
      if(result)return result;
    }
    return null;
  }
  function missionForDate(db,day,round,serviceDate) {
    const origin=serviceDate, random=dailyRandom("transfer/v1/"+db.edition+"/"+day+"/"+round);
    const boards=new Map(), name=db.name;
    const add=(key,leg)=>{if(!boards.has(key))boards.set(key,[]);boards.get(key).push(leg);};
    for(const row of db.rows) if(db.runs(row,origin)){
      for(let from=0;from<row.stops.length-1;from++){
        const start=name(row,from), dep=row.stops[from][2];
        if(dep>=1440)continue;
        for(let to=from+1;to<Math.min(row.stops.length,from+6);to++){
          if(globalThis.transferCoverage?.edition===db.edition && transferCoverage.missing[row.trip]?.includes(to-1))break;
          const end=name(row,to),arr=row.stops[to][1];
          if(start!==end && arr-dep>=20 && arr-dep<=220)
            add(start+"|"+end,{row,origin,from,to,start,end,dep,arr});
        }
      }
    }
    const corridors=new Map();
    for(const legs of boards.values())if(legs.length>=4){
      const ids=new Set();
      const distinct=legs.filter(l=>!ids.has(l.row.train)&&ids.add(l.row.train)).sort((a,b)=>a.dep-b.dep);
      if(distinct.length<4)continue;
      const start=legs[0].start;
      if(!corridors.has(start))corridors.set(start,[]);
      corridors.get(start).push(distinct);
    }
    const wait=round===1?25:15;
    let alternate;
    for(const incoming of shuffled([...corridors.values()].flat(),random).slice(0,600)){
      const via=incoming[0].end;
      for(const outgoing of shuffled(corridors.get(via)||[],random).slice(0,10)){
        if(outgoing[0].end===incoming[0].start)continue;
        const i=Math.floor(random()*(incoming.length-2));
        const first=incoming.slice(i,i+3);
        const pivot=outgoing.findIndex(b=>b.dep>=first[1].arr+wait);
        if(pivot<1||pivot+1>=outgoing.length)continue;
        const second=outgoing.slice(pivot-1,pivot+2);
        if(first.some(a=>second.some(b=>a.row.train===b.row.train)))continue;
        const delay=round===2?30:0;
        const routes=first.flatMap((a,x)=>second.map((b,y)=>({x,y,a,b,margin:b.dep-a.arr-(x===0?delay:0)})));
        const legal=routes.filter(r=>r.margin>=wait);
        if(legal.length<3 || legal.length===9 || !legal.some(r=>r.x!==legal[0].x) ||
          !legal.some(r=>r.y!==legal[0].y) || !legal.some(r=>r.margin<=90))continue;
        if(delay&&!routes.some(r=>!r.x && r.margin<wait && r.margin+delay>=wait))continue;
        const deadline=Math.min(...legal.map(r=>r.b.arr))+40;
        const allowed=legal.filter(r=>round!==1||r.b.arr<=deadline);
        const rank=r=>round===1?[-r.a.dep,r.b.arr]:[r.b.arr,-r.a.dep];
        const cmp=(a,b)=>rank(a)[0]-rank(b)[0]||rank(a)[1]-rank(b)[1];
        const best=allowed.sort(cmp)[0];
        if(best.margin>120 || (round===1&&!legal.some(r=>r.b.arr>deadline)))continue;
        if(delay){
          const prior=routes.filter(r=>r.margin+(r.x===0?delay:0)>=wait).sort(cmp)[0];
          if(cmp(prior,best)===0 || prior.x!==0)continue;
        }
        const mission={first,second,via,wait,delay,origin,deadline,round,day,best,routes,
          ok:r=>r.margin>=wait&&(round!==1||r.b.arr<=deadline)&&cmp(r,best)===0};
        // Prefer connections that do not take the player back through a stop they just visited.
        // A detour on one actual train is not a reason to discard that train.
        const before=new Set(first.flatMap(l=>l.row.stops.slice(l.from,l.to).map(s=>s[0])));
        const backtracks=second.some(l=>l.row.stops.slice(l.from+1,l.to+1).some(s=>before.has(s[0])));
        if(!backtracks)return mission;
        alternate??=mission;
      }
    }
    return alternate || null;
  }

  function missionPage(panel,db){
    const toolbar=el("div",undefined,"play-tools"), mode=el("select"), host=el("div",undefined,"local-form");
    mode.setAttribute("aria-label","每日玩法");
    mode.add(new Option("换乘挑战","dispatch"));mode.add(new Option("时刻计算练习","practice"));
    const points=note("");toolbar.append(mode,points);panel.append(toolbar,host);
    const key="railway-atlas-transfer-v1";
    let day="",round=0,progress=[],practice,timer,missions=[];
    const names=["抢先到达","赶上约定","晚点改签"];
    function save(){try{localStorage.setItem(key,JSON.stringify({day,edition:db.edition,round,progress}));}catch{}}
    function draw(){
      if(practice){practice.dispose();practice=null;}
      host.replaceChildren();points.textContent="";
      if(mode.value==="practice"){practice=dailyPage(host,db);return;}
      const m=missions[round]??=dispatchMission(db,day,round);
      if(!m){
        host.append(status("这期时刻没有合适的换乘组合。"),...names.map((title,i)=>button(title,()=>{round=i;draw();})),
          button("时刻计算练习",()=>{mode.value="practice";draw();}));return;
      }
      const score=progress[round], steps=el("div",undefined,"play-tools daily-steps");
      const identity=[...m.first,...m.second].map(r=>[r.row.trip,r.dep,r.arr,r.from,r.to].join("/")).join(",");
      if(score.identity!==identity)Object.assign(score,{identity,tries:0,solved:false});
      points.textContent=day+" · "+progress.filter(s=>s.solved).length+" / 3";
      names.forEach((title,i)=>{
        const chip=button((progress[i].solved?"✓ ":"")+title,()=>{round=i;save();draw();});
        chip.setAttribute("aria-pressed",String(i===round));steps.append(chip);
      });
      const goal=round===1?clock(m.deadline)+" 前或准点到达，尽量晚出发。同一出发时间选先到的。":
        (m.delay?m.first[0].row.train+" 途中延误 30 分钟，已更新到达时间。":"")+"选最早到达的组合。同一到达时间选晚出发的。";
      host.append(steps,el("h3",m.first[0].start+" → "+m.second[0].end),
        el("p",goal),note(m.origin+" 排图 · 只比较下方六班车 · 在"+m.via+"同站换乘，至少留 "+m.wait+" 分钟"));
      const picked=score.solved?[score.x,score.y]:[-1,-1],sets=[],feedback=status(),summary=note("");
      const confirm=button("确定行程",()=>{
        if(refresh()||score.solved)return;
        const route=selected();if(!route)return;
        score.tries++;
        if(m.ok(route)){Object.assign(score,{solved:true,x:route.x,y:route.y});save();draw();return;}
        save();
        feedback.textContent=route.margin<0?"第二班已经开走，换一班更晚的车。":
          route.margin<m.wait?"只留了 "+route.margin+" 分钟，换乘时间不够。":
          round===1&&route.b.arr>m.deadline?"这班赶不上约定，试试更早到达的车。":
          round===1?(route.a.dep===m.best.a.dep?"首程已经最晚，再换一班更早到的接续车。":"能赶上。再找找有没有更晚的出发方案。"):"可以换乘。再比较终到时间和出发时间。";
      },"primary-button");
      const selected=()=>m.routes.find(r=>r.x===picked[0]&&r.y===picked[1]);
      const update=()=>{
        sets.forEach((buttons,i)=>buttons.forEach((b,j)=>b.setAttribute("aria-pressed",String(picked[i]===j))));
        const route=selected();confirm.disabled=!route;
        summary.textContent=route?route.a.row.train+" → "+route.b.row.train+" · "+(route.margin<0?"错过 "+(-route.margin)+" 分钟":"换乘 "+route.margin+" 分钟")+" · "+clock(route.b.arr)+" 到达":"";
        feedback.textContent="";
      };
      [m.first,m.second].forEach((legs,i)=>{
        const group=el("div",undefined,"dispatch-board");
        group.setAttribute("role","group");group.setAttribute("aria-label",i?"接续车次":"首程车次");
        host.append(el("strong",legs[0].start+" → "+legs[0].end),group);
        sets.push(legs.map((leg,j)=>{
          const b=button("",()=>{picked[i]=j;update();},"dispatch-ticket");
          const delay=i===0&&j===0?m.delay:0;
          b.append(el("b",leg.row.train),el("span",clock(leg.dep)),el("span","↓ "+clock(leg.arr+delay)));
          if(delay)b.append(el("small","预计到达"));
          b.disabled=score.solved;group.append(b);return b;
        }));
      });
      update();host.append(summary,feedback);
      if(!score.solved){host.append(confirm);return;}
      const route=selected();
      feedback.textContent="选对了 · 第 "+score.tries+" 次完成";
      const next=progress.findIndex(s=>!s.solved);
      if(next>=0)host.append(button("下一关",()=>{round=next;save();draw();},"primary-button"));
      else host.append(el("h3","今日三关完成 · "+progress.filter(s=>s.tries===1).length+" 关一次选对"));
      for(const leg of [route.a,route.b]){const box=journeyButton(db,leg);box.querySelector("button").textContent="回放 "+leg.row.train+" · "+leg.start+" → "+leg.end;host.append(box);}
    }
    function refresh(){
      const now=civilDay();if(now===day)return false;
      day=now;missions=[];round=0;let saved;
      try{saved=JSON.parse(localStorage.getItem(key));}catch{}
      if(saved?.day!==day||saved?.edition!==db.edition)saved=null;
      if([0,1,2].includes(saved?.round))round=saved.round;
      progress=names.map((_,i)=>{const s=saved?.progress?.[i];return s&&minute(s.tries)&&(!s.solved||[s.x,s.y].every(n=>[0,1,2].includes(n)))?s:{tries:0,solved:false};});
      clearTimeout(timer);timer=setTimeout(refresh,DAY-(Date.now()+SHANGHAI)%DAY+50);
      draw();return true;
    }
    mode.onchange=draw;
    const visible=()=>{if(!document.hidden)refresh();};
    document.addEventListener("visibilitychange",visible);window.addEventListener("pageshow",refresh);
    refresh.dispose=()=>{clearTimeout(timer);practice?.dispose();document.removeEventListener("visibilitychange",visible);window.removeEventListener("pageshow",refresh);};
    refresh();return refresh;
  }

  function dailyPage(panel, db) {
    const storageKey="railway-atlas-game-daily-v1";
    let day="", tasks=[], scores=[], round=0, timer;
    function save() {
      try {localStorage.setItem(storageKey,JSON.stringify({...scores[0],day,round,scores}));} catch {}
    }
    function draw() {
      const task=tasks[round], score=scores[round];
      const {row,origin,from,to,kind}=task, stops=row.stops;
      const a=db.name(row,from), b=db.name(row,to);
      const labels=["今日首题","停站时间","全程历时","最长停站","纯运行时间"];
      const steps=el("div",undefined,"play-tools daily-steps");
      for(let i=0;i<tasks.length;i++) {
        const chip=button((i+1)+" · "+(scores[i].solved?"完成":labels[i]),()=>{round=i;save();draw();});
        chip.setAttribute("aria-pressed",String(i===round));steps.append(chip);
      }
      const header=el("div",undefined,"play-tools");
      header.append(el("h3",day+" 每日时刻"),note(scores.filter(s=>s.solved).length+" / 5 题"));
      const question=kind==="dwell" ? "在"+a+"停几分钟？" : kind==="moving" ? "扣除所有中途停车，实际运行几分钟？" :
        kind==="longest" ? "中途最长一次停车是几分钟？" : "从"+a+"到"+b+"要坐几分钟？";
      const excerpt=el("div",undefined,"call-sheet");
      const calls=kind==="dwell"?[from]:kind==="moving"||kind==="longest"?stops.map((_,i)=>i):[from,to];
      for(const i of calls) {
        const entry=el("div");
        entry.append(el("strong",db.name(row,i)),el("span",i===0?"始发":clock(stops[i][1])+" 到"),
          el("span",i===stops.length-1?"终到":clock(stops[i][2])+" 开"));
        excerpt.append(entry);
      }
      const form=el("form",undefined,"local-form"), input=el("input"), message=status();
      input.type="number";input.min="0";input.step="1";input.required=true;input.inputMode="numeric";
      form.append(labelled("你的答案（分钟）",input),submit("提交答案"));
      panel.replaceChildren(header,steps,note(row.train+" 次 · 快照始发日 "+origin),el("h3",question),excerpt,form,message);
      if(score.solved){
        form.hidden=true;
        message.textContent="答对了，"+task.answer+" 分钟。共作答 "+score.attempts+" 次。";
        const next=scores.findIndex((s,i)=>!s.solved && i>round);
        if(scores.some(s=>!s.solved))panel.append(button("下一题",()=>{round=next>=0?next:scores.findIndex(s=>!s.solved);save();draw();},"primary-button"));
        else panel.append(el("h3","五题完成 · "+scores.filter(s=>s.attempts===1).length+" 题一次答对"));
        panel.append(journeyButton(db,task));
      } else if(score.attempts) message.textContent="已试过 "+score.attempts+" 次，再核对到开时刻和跨日标记。";
      form.onsubmit=event=>{
        event.preventDefault(); if(refresh() || score.solved)return;
        score.solved=gradeMinutes(task,input.value); score.attempts++; save();
        if(score.solved) draw();
        else {message.textContent=(Number(input.value)>task.answer?"偏长了":"偏短了")+"，再核对到开时刻和跨日标记。";input.select();}
      };
    }
    function refresh(){
      const next=civilDay();
      if(day===next)return false;
      day=next; round=0;
      tasks=Array.from({length:5},(_,i)=>dailyTask(db,day,i));
      let saved;try {saved=JSON.parse(localStorage.getItem(storageKey));}catch{}
      scores=tasks.map((task,i)=>{
        const old=saved?.scores?.[i] || (i===0?saved:null);
        return old?.key===task.key && minute(old.attempts) ? {key:task.key,attempts:old.attempts,solved:old.solved===true} :
          {key:task.key,attempts:0,solved:false};
      });
      if(saved?.day===day && Number.isInteger(saved.round) && tasks[saved.round])round=saved.round;
      clearTimeout(timer);timer=setTimeout(refresh,DAY-(Date.now()+SHANGHAI)%DAY+30);
      draw();return true;
    }
    const visible=()=>{if(!document.hidden)refresh();};
    document.addEventListener("visibilitychange",visible);window.addEventListener("pageshow",refresh);
    refresh.dispose=()=>{clearTimeout(timer);document.removeEventListener("visibilitychange",visible);window.removeEventListener("pageshow",refresh);};
    refresh();return refresh;
  }
  function register() {
    const workspace = document.querySelector('[data-page="experiences"]');
    const tabs = workspace?.querySelector(".experience-tabs");
    if (!tabs || tabs.querySelector('[data-experience="rail-blind"]')) return;
    const style=el("style");
    style.textContent=`
      .dispatch-board {display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px}
      .dispatch-ticket {display:grid;justify-items:start;gap:5px;padding:10px;border-radius:8px;font:14px system-ui;font-variant-numeric:tabular-nums;background:transparent;color:inherit;border:1px solid color-mix(in srgb,currentColor 28%, transparent);cursor:pointer}
      .dispatch-ticket b {font-size:18px}
      .dispatch-ticket[aria-pressed=true] {background:#12685e;color:#fff;border-color:#12685e;opacity:1}
      .dispatch-ticket:focus-visible {outline:2px solid #dba345}
      .play-tools {display:flex;flex-wrap:wrap;align-items:center;gap:7px}
      .play-tools :is(select,button) {width:auto;max-width:100%;min-height:34px;font-size:13px}
      .play-tools .panel-note {margin-inline-start:auto;font-variant-numeric:tabular-nums}
      [data-experience-page^=rail-] {grid-template-columns:minmax(0,1fr);gap:10px}
      [data-experience-page^=rail-] .quiz-canvas {width:100%;max-height:280px;object-fit:contain;aspect-ratio:8/5;background:#142b33;border-radius:8px}
      [data-experience-page^=rail-] .quiz-choice {font-size:14px;white-space:normal;min-height:42px;text-align:center;line-height:1.4}
      [data-experience-page^=rail-] .quiz-choice.correct {color:#fff;background:#167359}
      [data-experience-page^=rail-] .quiz-choice.incorrect {border:1px dashed #d9805c}
      [data-experience-page^=rail-] progress {accent-color:var(--accent,#087a71);height:6px;width:100%}
      [data-experience-page^=rail-] h3 {font-size:16px;margin:4px 0;white-space:normal}
      .puzzle-strip {display:grid;grid-template-columns:repeat(auto-fit,minmax(88px,1fr));padding:0;list-style:none;gap:6px;margin:4px 0}
      .puzzle-strip li {margin:0;border:1px dashed color-mix(in srgb,currentColor 22%,transparent);color:var(--muted,GrayText);border-radius:6px;display:grid;place-items:center;min-height:40px;font-size:13px;font-variant-numeric:tabular-nums}
      .puzzle-strip li button {height:100%;width:100%;color:white;background:#097268}
      .puzzle-strip li.misplaced button {background:#a6422b}
      .daily-steps button {flex:1 0 auto;min-width:48px;white-space:nowrap;padding:4px 7px}
      .daily-steps [aria-pressed=true] {background:#17675f;color:white}
      .call-sheet {display:grid;max-height:36vh;overflow:auto;overscroll-behavior:contain;min-width:0}
      .call-sheet>div {display:grid;grid-template-columns:1fr 1.25fr 1.25fr;align-items:center;gap:5px;padding:10px 6px;border-bottom:1px solid color-mix(in srgb,currentColor 14%,transparent);font-size:13px;font-variant-numeric:tabular-nums}
      .call-sheet>div:nth-child(odd) {background:color-mix(in srgb,currentColor 4%,transparent)}
      .call-sheet span {text-align:right}
    `;
    document.head.append(style);
    let db, current;
    function getCatalog() {
      const data=globalThis.atlasRailDirectory;
      if (!db || current!==data) {db=catalog(data); current=data;}
      return db;
    }
    for (const [id, title, setup] of [
      ["rail-blind", "车次盲盒", blindPage], ["rail-detective", "铁路侦探", detectivePage],
      ["rail-puzzle", "站序拼图", puzzlePage], ["rail-daily", "每日时刻", missionPage]
    ]) {
      const panel = el("section", undefined, "experience-page");
      panel.dataset.experiencePage = id; panel.id = "rail-games-page-" + id; panel.hidden = true;
      panel.setAttribute("aria-label", title);
      let ready = false, onReopen, pending=false, activeData;
      function start() {
        if (globalThis.RoamFeed && !RoamFeed.complete) {
          pending=true;
          panel.replaceChildren(status(RoamFeed.message),button("刷新资料",()=>RoamFeed.refresh()));
          return;
        }
        try {
          const next=getCatalog();
          if(ready && activeData===current){onReopen?.();return;}
          onReopen?.dispose?.();
          activeData=current; pending=false;
          panel.replaceChildren();
          onReopen=setup(panel,next); ready=true;
        } catch (error) { ready=false;panel.replaceChildren(status(error.message)); }
      }
      window.addEventListener("atlas-directory",({detail})=>{
        if (pending && !panel.hidden) start();
        if (ready && detail.done && activeData!==detail.data) {
          if (activeData.version && activeData.version===detail.data.version) activeData=detail.data;
          else if(!panel.hidden && !panel.querySelector(".play-reload"))
            panel.prepend(button("使用新题库重新开局",start,"text-button play-reload"));
        }
      });
      window.addEventListener("atlas-directory-error",()=>{if(pending&&!panel.hidden)start();});
      const tab = button(title, () => {
        setExperiencePage(id);
        start();
      }, "experience-tab");
      tab.dataset.experience = id; tab.setAttribute("aria-controls", panel.id);
      tabs.append(tab); workspace.append(panel);
    }
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", register, {once: true});
  else register();
})();
