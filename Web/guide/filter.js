(() => {
  const select = document.getElementById("platform");
  const rows = [...document.querySelectorAll("[data-for]")];
  const incoming = new URL(location.href).searchParams.get("platform");
  if ([...select.options].some(o => o.value === incoming)) select.value = incoming;
  function show() {
    for (const row of rows) row.hidden = select.value !== "all" && !row.dataset.for.split(" ").includes(select.value);
    document.getElementById("filterStatus").textContent = select.value === "all" ? "" : `当前：${select.selectedOptions[0].textContent}`;
  }
  select.addEventListener("change", () => {
    show();
    const u=new URL(location.href);
    if(select.value==="all")u.searchParams.delete("platform");else u.searchParams.set("platform",select.value);
    if(u.hash.startsWith("#candidate-"))u.hash=select.value==="all"?"candidate":"candidate-"+select.value;
    try {history.replaceState(null,"",u.href);} catch { /* Local files can still filter without changing the address. */ }
  });
  show();
  document.getElementById("filterBox").hidden = false;
})();
