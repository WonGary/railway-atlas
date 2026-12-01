chrome.action.onClicked.addListener(async tab => {
  let target;
  try { target = new URL(tab.url); } catch { /* toolbar can be used on an empty tab */ }
  if (!tab.id) return;
  try {
    if (target?.origin !== 'https://cx.12306.cn' || target.pathname !== '/tlcx/jfinformation.html') {
      await chrome.action.setBadgeText({tabId: tab.id, text: '积分页'});
      await chrome.action.setTitle({tabId: tab.id, title: '请先打开 12306 会员中心的积分查询结果页'});
      return;
    }
    await chrome.action.setBadgeText({tabId: tab.id, text: ''});
    await chrome.scripting.executeScript({target: {tabId: tab.id}, files: ['ledger.js','panel.js']});
  } catch {
    await chrome.action.setBadgeText({tabId: tab.id, text: '!'}).catch(() => {});
  }
});
