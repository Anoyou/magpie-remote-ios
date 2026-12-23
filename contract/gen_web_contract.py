#!/usr/bin/env python3
"""Writes spec/web-contract.json (the routes/fields Magpie Remote relies on in magpie's web-page API)
and, with --check <magpie checkout>, verifies every anchor/action/json tag still exists there.
Exit 1 on drift. Used for the weekly CI diff against new magpie releases."""
import json, os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__))
G = "internal/gui/"

def R(method, path, file, actions=None, req=None, res=None, tags=None, note=None, contains=None):
    d = {"method": method, "path": path, "source": file,
         "anchor": f'mux.HandleFunc("{method} {path}"', "actions": actions or [],
         "fields": {"request": req or [], "response": res or []}}
    if tags: d["goTags"] = tags          # [{file, tags[]}] json tags that must exist
    if note: d["note"] = note
    if contains: d["contains"] = contains  # source snippets the App relies on (values that aren't `case "x"`)
    return d

PROVIDER_RES = ["providers[].id","providers[].name","providers[].icon","providers[].preset","providers[].host","providers[].chat","providers[].responses","providers[].anthropic","providers[].gemini?","providers[].baseAPI?","providers[].headers?","providers[].proxy","providers[].key.set","providers[].key.masked","providers[].key.optional","providers[].ready","providers[].off","providers[].chosen","providers[].fallback","providers[].routing","providers[].affinity","providers[].models[].id","providers[].models[].name","providers[].models[].on","providers[].models[].context?","providers[].models[].efforts?","providers[].models[].images","providers[].exposed","providers[].noModels","providers[].bestInFamily","providers[].fetched?","providers[].listError?","providers[].agents[].id","providers[].agents[].current","providers[].agents[].model?","providers[].keyList[].id","providers[].keyList[].name?","providers[].keyList[].masked","providers[].keyList[].active","providers[].keyList[].on","providers[].account?.agent","providers[].account?.user","providers[].account?.plan?","providers[].account?.agentName","presets[].id","gateway.url","gateway.lan","gateway.lanURLs?","gateway.running","gateway.version?","gateway.models","moved?","added?","had?","removed?","plugins[].pid","plugins[].name","plugins[].spec","plugins[].options[]?.key","plugins[].options[]?.label","plugins[].options[]?.on"]
PROVIDER_TAGS = [
 {"file": G+"plugins.go", "tags": ["id","pid","name","icon","spec","methods","signedIn","models","options","on"]},
 {"file": "internal/plugin/providers.go", "tags": ["key","label","description","default","confirm"]},
 {"file": G+"providers.go", "tags": ["providers","presets","excluded","gateway","moved","added","had","removed","id","name","icon","preset","host","chat","responses","anthropic","gemini","baseAPI","headers","proxy","key","set","masked","optional","ready","off","chosen","fallback","routing","affinity","models","on","context","efforts","images","exposed","noModels","bestInFamily","fetched","listError","agents","current","model","keyList","account","agentName","url","lan","lanURLs","running","version"]},
 {"file": "internal/provider/keys.go", "tags": ["id","name","masked","active","on","protocol","weight","plan","rest"]},
 {"file": "internal/provider/account.go", "tags": ["agent","user","plan"]},
 {"file": "internal/provider/provider.go", "tags": ["id","name","preset","key","chat","responses","anthropic","gemini","baseAPI","fallback","routing","affinity","headers","models","noModels","bestInFamily","off","proxy","keepLogin","keepLoginAs"]},
]
PROV_ACTIONS = ["show","move","adopt","moveback","quiet","tuck","untuck","forget","keychain-retry","save","key","name","efforts","images","arrange","accountmodels","accountcap","accountname","windowcap","accountconcurrency","accountweight","route","off","on","keeplogin","switchonly","capstop","capcareful","affinity","sink","delete","teststop","test","detect","balance","unfetch","list","models"]
PROV_REQ_TAGS = ["proxy","insecureTLS","limitRestOff","maxConcurrency","queueLimit","queueWait","maxRPM","limit","rateWindows","priceRate","accountOrder","new","clearBalanceToken","accessKeyID","clearAccessKey","from","copyOf","model","modelName","efforts","images","modelPrefs","outputs","compacts","routing","affinity","sink","nativeCompaction","authHeader","test","as","run","detectModels","picked","account","allow","cap","window","weight","alias","typed","base","noModels","bestInFamily"]
GROUP_ACTIONS = ["found","ofone","skip","save","delete","show","refind","copy","share","template","switch","pin","arrange","defaults","restore","pick","first"]
KEYS_ACTIONS = ["add","import","protocol","weight","plan","use","remove","remove-many","rename","replace","on","off"]
CK_ACTIONS = ["add-key","rotate-key","rename-key","limit-key","reset-limit-key","models-key","accounts-key","quotas-key","issuer-key","access-key","on-key","off-key","remove-key","move-key","copy-key"]
AGENT_ACTIONS = ["reapply","keep","connect","disconnect"]
# a sessions.Session as /api/sessions and /api/sessions/manage list it (internal/sessions/sessions.go)
SESSION_ROW = lambda p: [p+x for x in ["agent","id","cwd","title","nickname?","start","last","models","input","output","cache_read","cache_write","cost","unpriced","path","transcript?","subagents?","gateway?","model_effort?","via?"]]
SESSION_TAGS = [{"file":"internal/sessions/sessions.go","tags":["read_only","gateway","agent","id","cwd","title","nickname","start","last","role","model_effort","models","cost","unpriced","resume","path","transcript","subagents","input","output","cache_read","cache_write","model","effort","priced"]},
 {"file":"internal/sessions/subagents.go","tags":["id","title","kind","last"]},
 {"file":"internal/usage/usage.go","tags":["provider","model","calls","tokens"]}]

UPDATE_STATES = ["checking","latest","found","downloading","ready","available","source","error","blocked"]
UPDATE_RES = ["state","current","latest?","notes?","url?","stuck?","stuckDir?","packaged?.manager","packaged?.command?","retry?","mirror?","network?","error?","done?","total?","size?","blocked?.version","blocked?.error","busy?.requests","busy?.tools","waiting?","gaveUp?","handover?"]
UPDATE_TAGS = [{"file":G+"update.go","tags":["state","current","latest","notes","url","stuck","stuckDir","packaged","retry","mirror","network","error","done","blocked","total","size","busy","waiting","gaveUp","handover","manager","package","command"]},
 {"file":"internal/update/blocked.go","tags":["version","error","policy"]},{"file":"internal/gateway/busy.go","tags":["requests","tools"]}]
TUNE_TAGS = [{"file":G+"tune.go","tags":["knob","model","setting","compact","ttl","own","async","percent","value","window","held","days","agents","agent","calls","advice"]},
 {"file":"internal/agent/tune.go","tags":["value","source","locked","ours"]},
 {"file":"internal/tune/tune.go","tags":["model","current","window","best","cost","low","curve","facts","wait","wait_best","cheapest","wait_cheapest","short","hour","calls","streams","compacts","peak","after","growth","rework","long","quick","pause","away","sessions","took","timed"]},
 {"file":"internal/agent/codex_async.go","tags":["kind","version"]}]
PM_RES = ["on","chosen?","model","supported","installed","size","downloading?","done?","total?","error?","running?","device?","via?","gpu?","gpuError?","failed?","minScore","defaultScore","models[].model","models[].supported","models[].installed","models[].size"]
PM_TAGS = [{"file":G+"privacymodel.go","tags":["on","chosen","minScore","defaultScore","models"]},
 {"file":"internal/pii/pii.go","tags":["model","supported","installed","size","downloading","done","total","error","running","device","via","gpu","loadMs","gpuError","failed","loading","waiting"]}]

PLUGIN_OPS = ["add","remove","update","upgrade","off","options","prefer"]
PLUGINS_RES = ["plugins[].spec","plugins[].off?","plugins[].options?","plugins[].error?","plugins[].providers","plugins[].version?","plugins[].latest?","plugins[].icon?","plugins[].package?","plugins[].ownName?","plugins[].commit?","plugins[].head?","plugins[].optionsExample?","plugins[].isMiddleware?","plugins[].isGateway?","plugins[].isAgent?","plugins[].page?.title?","plugins[].page?.reads","plugins[].panels[]?.slot","plugins[].tools[]?.name","bun","bunVersion","error?","mirror",
 # 插件页对齐官方（feat/plugins-parity）
 "plugins[].page?.replaces?","plugins[].panels[]?.title?","plugins[].panelReads?","plugins[].actions[]?.menu","plugins[].actions[]?.title?","plugins[].tools[]?.description?","plugins[].tools[]?.mcp",
 "plugins[].moved","plugins[].serves?","plugins[].named?","plugins[].autoUpdated?.from","plugins[].autoUpdated?.to","plugins[].autoUpdated?.at",
 "plugins[].middleware?.hooks","plugins[].middleware?.calls","plugins[].middleware?.avgMicros","plugins[].middleware?.failures","plugins[].middleware?.error?","plugins[].middleware?.strategies?","plugins[].middleware?.usage?","plugins[].middleware?.rows?","plugins[].middleware?.dropped?",
 "plugins[].gateway?.calls","plugins[].gateway?.failures","plugins[].gateway?.avgMillis","plugins[].gateway?.lastOutcome","plugins[].gateway?.lastBytes",
 "plugins[].agent?.name?","plugins[].agent?.error?","plugins[].middlewareOnly?","plugins[].gatewayOnly?","plugins[].inMagpieOnly?",
 "plugins[].clashes[]?.id","plugins[].clashes[]?.by","plugins[].clashes[]?.with","plugins[].clashes[]?.name",
 "picker","movable[]?.id","movable[]?.name","movable[]?.package","movable[]?.accounts","registry.url","registry.from","registry.var?","registry.path?"]
PLUGINS_TAGS = [
 {"file": G+"plugins.go", "tags": ["plugins","bun","bunVersion","error","mirror","providers","version","latest","icon","package","ownName","commit","head","optionsExample","isMiddleware","isGateway","isAgent","page","panels","tools","title","reads","slot","name","listings","npm",
   "replaces","panelReads","actions","menu","description","mcp","moved","serves","named","autoUpdated","middleware","gateway","agent","middlewareOnly","gatewayOnly","inMagpieOnly","clashes","picker","movable","registry"]},
 {"file": "internal/plugin/store.go", "tags": ["spec","off","options"]},
 {"file": "internal/plugin/updates.go", "tags": ["from","to","at"]},
 {"file": "internal/middleware/middleware.go", "tags": ["hooks","events","error","calls","avgMicros","failures","lastError","strategies","orders","usage","rows","dropped"]},
 {"file": "internal/plugin/gateway.go", "tags": ["calls","failures","avgMillis","lastOutcome","lastBytes"]},
 {"file": "internal/plugin/host.go", "tags": ["id","by","with"]},
 {"file": "internal/provider/migrate.go", "tags": ["id","name","package","accounts"]},
 {"file": "internal/plugin/registry.go", "tags": ["url","from","var","path"]},
]
NPM_TAGS = {"file": "internal/plugin/market.go", "tags": ["version","description","publisher","license","homepage","repository","weekly","icon"]}

# 资源库（internal/library 的各 *View；internal/gui/library.go 的 libraryJSON）
LIB_ACTIONS = ["instructions/save","instructions/import","servers/save","servers/agents","servers/hub","servers/tools","servers/agents-all","servers/remove","servers/remove-all","servers/import","servers/remove-found",
 "hooks/save","hooks/agents","hooks/remove","hooks/remove-all","subagents/save","subagents/agents","subagents/remove",
 "skills/install","skills/update","skills/remove-gone","skills/update-all","skills/agents","skills/here","skills/agents-all","skills/remove","skills/remove-all","skills/add-new","skills/ignore-new","skills/import","skills/import-all","skills/remove-found","skills/hand-over","skills/how",
 "market/server","market/skill","all/sync"]
LIB_RES = ["agents[].id","agents[].name","agents[].icon","agents[].instructions?","agents[].mcp?","agents[].skills?","agents[].skillsAlso?","agents[].noSSE?","agents[].noRemote?","agents[].noEnvRefs?","agents[].toolsOff?","agents[].startup?","agents[].mcpVia?","agents[].how?","agents[].gone?","agents[].asleep?","agents[].unseen?",
 "servers[].name","servers[].transport","servers[].command?","servers[].args?","servers[].env?","servers[].url?","servers[].headers?","servers[].agents","servers[].disabledTools?","servers[].oauth?.clientId","servers[].startupTimeout?","servers[].local?","servers[].hub?","servers[].icon?","servers[].problems?","servers[].signIn?.signedIn","servers[].signIn?.dead?",
 "hooks[].name","hooks[].description?","hooks[].event","hooks[].matcher?","hooks[].command","hooks[].timeout?","hooks[].agents","hooks[].problems?","hookAgents[].id","hookAgents[].no?","hookAgents[].wsl?","hookAgents[].off?","hookAgents[].events?",
 "subagents[].name","subagents[].description","subagents[].prompt","subagents[].skills?","subagents[].mcp?","subagents[].agents","subagents[].problems?","subagentAgents[].id","subagentAgents[].no?","subagentAgents[].wsl?","subagentAgents[].skills?","subagentAgents[].mcp?",
 "foundServers[].server","foundServers[].others?","foundServers[].own?",
 "skills[].name","skills[].description","skills[].source?","skills[].kind","skills[].origin?","skills[].repo?","skills[].icon?","skills[].agents","skills[].missing?","skills[].problems?","skills[].check?.status","skills[].check?.url?","skills[].check?.error?","skills[].always?","skills[].shared?","skills[].sharedElsewhere?","skills[].behind?","skills[].edited?","skills[].gone?","skills[].offHere?",
 "foundSkills[].name","foundSkills[].description","foundSkills[].agents","foundSkills[].others?","foundSkills[].link?","foundSkills[].shared?","newSkills[].id","newSkills[].name","newSkills[].repo","newSkills[].agents",
 "projects[].dir","projects[].name","projects[].copy","projects[].skills","projects[].servers","projects[].missing?",
 "instructions.shared","instructions.sets[].id","instructions.sets[].name","instructions.sets[].text","instructions.sets[].active?","instructions.sets[].file?","instructions.agents[].agent","instructions.agents[].name","instructions.agents[].path","instructions.agents[].on","instructions.agents[].extra","instructions.agents[].own","instructions.agents[].edited?","instructions.agents[].override?","instructions.agents[].asleep?","instructions.agents[].unseen?",
 "dir","backups","copySkills","mcpHub","hubPath","checkDue?","partial?","home","problems[]?.agent","problems[]?.what","problems[]?.error","problems[]?.own?",
 "result?.changed","result?.problems","result?.backup?","result?.updated?","result?.unupdated?","result?.gone?","result?.installed?","result?.had?","result?.skipped?"]
LIB_TAGS = [
 {"file": G+"library.go", "tags": ["result","home","problems","part","instructions"]},
 {"file": "internal/library/sync.go", "tags": ["agents","servers","hooks","hookAgents","subagents","subagentAgents","foundServers","skills","foundSkills","newSkills","projects","instructions","dir","backups","skillGroups","copySkills","mcpHub","hubPath","checkDue","partial",
   "id","name","icon","mcp","skillsAlso","note","noSSE","noRemote","noEnvRefs","toolsOff","startup","mcpVia","hub","how","howOwn","mustCopy","gone","asleep","unseen",
   "problems","signIn","description","source","kind","origin","repo","missing","check","always","shared","sharedElsewhere","behind","edited","offHere",
   "changed","backup","updated","unupdated","unimported","unremoved","unmoved","installed","had","skipped","agent","what","error","own"]},
 {"file": "internal/library/mcp.go", "tags": ["name","transport","command","args","env","url","headers","agents","disabledTools","oauth","startupTimeout","local","plugin","hub","clientId","clientSecret","callbackPort","server","others","icon","own"]},
 {"file": "internal/library/skills.go", "tags": ["name","description","agents","others","copies","link","shared","library"]},
 {"file": "internal/library/skillcheck.go", "tags": ["status","commit","date","message","url","error"]},
 {"file": "internal/library/skillnew.go", "tags": ["id","name","description","repo","ref","path","from","agents"]},
 {"file": "internal/library/hooks.go", "tags": ["name","description","event","matcher","command","timeout","agents","native","problems","id","file","no","wsl","off","events"]},
 {"file": "internal/library/subagents.go", "tags": ["name","description","prompt","skills","mcp","agents","files","problems","id","dir","no","wsl"]},
 {"file": "internal/library/instructions.go", "tags": ["shared","sets","agents","id","name","text","file","agent","icon","path","on","extra","own","edited","override","profile","asleep","unseen"]},
 {"file": "internal/library/projects.go", "tags": ["dir","name","copy","skills","placed","servers","wrote","missing","problems"]},
 {"file": "internal/mcpauth/mcpauth.go", "tags": ["signedIn","dead"]},
]
RTK_RES = ["path?","version?","gain?.commands","gain?.saved","gain?.pct","gainErr?","latest?","upgrade?","noUpgrade?","waiting?","waitingHas?","offPath?","pathDir?","agents[].id","agents[].name","agents[].icon","agents[].on","agents[].blocked?","agents[].noHook?","agents[].asleep?","url","install?","restart?"]
RTK_TAGS = [{"file": "internal/library/rtk.go", "tags": ["path","version","gain","gainErr","codexSandbox","days","latest","upgrade","noUpgrade","manual","admin","waiting","waitingHas","note","pathDir","pathLink","offPath","agents","wsl","url","install","restart","backup","id","name","icon","on","blocked","noHook","asleep","commands","input","saved","pct"]}]

routes = [
 R("GET","/api/settings",G+"api.go", res=["version","gateway","lan?","port?","lanURLs?","lanPublic?","publicURL?","onNetwork?","addrEnv?","allowIPs?","lanKeyId?","disabledModels?","web?","gatewayOn?","dir",
        # 第二轮对齐官方（feat/parity-gaps2）：Agent 排序 / 隐藏、停用的模型
        "agentOrder?","agentsHidden?","agentsShown?","disabledHits?","titleModels[].id","titleModels[].name","titleModels[].provider","titleModels[].providerName"],
   tags=[{"file":G+"api.go","tags":["version","dir","gateway","lanURLs","lanPublic","publicURL","onNetwork","addrEnv","web","gatewayOn","disabledHits","titleModels"]},{"file":"internal/settings/settings.go","tags":["lan","port","allowIPs","lanKeyId","disabledModels","corsOrigins","agentOrder","agentsHidden","agentsShown"]},{"file":G+"groups.go","tags":["id","name","provider","providerName"]}]),
 R("GET","/api/update",G+"update.go", res=UPDATE_RES, tags=UPDATE_TAGS, note="?fresh=1 asks the feed again when stale; ?lang=zh for Chinese notes",
   contains=['r.URL.Query().Get("fresh") == "1"', 'updates.jsonIn(askedLang(r))'] + ['"%s"' % s for s in UPDATE_STATES]),
 R("POST","/api/update/check",G+"update.go", res=["<updateJSON>"], contains=["updates.check()"]),
 R("GET","/api/update/notes",G+"update.go", res=["latest?","releases[].version","releases[].notes","releases[].url?","releases[].pending?","error?"],
   tags=[{"file":G+"update.go","tags":["latest","releases","error"]},{"file":"internal/update/notes.go","tags":["version","notes","url","pending"]}]),
 R("POST","/api/update/install",G+"update.go", req=["when?"], res=["<updateJSON>","204 = restarting"],
   tags=[{"file":G+"update.go","tags":["view","when"]}],
   contains=['in.When == "cancel"', 'in.When != "now"', 'rw.WriteHeader(http.StatusNoContent)', 'j.State == "error" && j.Retry, j.State == "found"', 'j.State == "available" && j.URL != ""'],
   note="found/error+retry: starts the download; ready: 204 then the host restarts (busy: waits unless when=now); available: opens the release page on the Mac only, so the App never sends it"),
 R("GET","/api/tune",G+"tune.go", res=["days","agents[].agent","agents[].calls","agents[].advice[].knob","agents[].advice[].model?","agents[].advice[].setting.value?","agents[].advice[].setting.source?","agents[].advice[].setting.locked?","agents[].advice[].setting.ours?","agents[].advice[].compact?.current","agents[].advice[].compact?.window","agents[].advice[].compact?.best","agents[].advice[].compact?.cost","agents[].advice[].compact?.low","agents[].advice[].compact?.curve","agents[].advice[].compact?.facts","agents[].advice[].ttl?.current","agents[].advice[].ttl?.best","agents[].advice[].ttl?.cost","agents[].advice[].ttl?.low","agents[].advice[].own?.model","agents[].advice[].async?.percent"],
   tags=TUNE_TAGS, contains=['days <= 0 || days > 30', 'func adviseOf(by map[string][]tune.Call, days int, home string) tuneState {'], note="?days=1..30 (else 7)"),
 R("POST","/api/tune/apply",G+"tune.go", req=["agent","knob","model","value"], res=["<agent.TuneSetting>"], tags=[{"file":"internal/agent/tune.go","tags":["value","source","locked","ours"]}],
   contains=["Agent, Knob, Model, Value string"], note="untagged struct; knob compact|cache_ttl|subagent_cache_ttl|async_compact"),
 R("POST","/api/tune/undo",G+"tune.go", req=["agent","knob","model"], res=["<agent.TuneSetting>"], contains=["return t.TuneUndo(in.Knob, in.Model)"]),
 R("GET","/api/privacy-model",G+"privacymodel.go", res=PM_RES, tags=PM_TAGS),
 R("POST","/api/privacy-model",G+"privacymodel.go", actions=["pick","score","on","off","cancel","remove"], req=["do","model?","score?"], res=["<privacyModelJSON>"],
   tags=[{"file":G+"privacymodel.go","tags":["do","model","score"]}],
   contains=['if in.Model != "" && !slices.ContainsFunc(models(), func(m pii.Model) bool { return m.ID() == in.Model })', 'in.Score >= pii.Floor && in.Score < 1',
             {"file": "internal/pii/pii.go", "contains": ['PrivacyFilter = "privacy-filter"', 'AstrLinkGuard = "astrlink-guard"', 'const Floor = guard.Floor']},
             {"file": "internal/pii/guard/guard.go", "contains": ["const Floor = 0.5"]}], note="model must be privacy-filter or astrlink-guard; score 0 = model default"),
 R("GET","/api/state",G+"api.go", res=["agents[].id","agents[].name","agents[].icon","agents[].path","agents[].fields[].key","agents[].fields[].label","agents[].fields[].value","agents[].fields[].options[]?.value","agents[].fields[].options[]?.label?","agents[].fields[].options[]?.note","agents[].fields[].options[]?.group?","agents[].fields[].options[]?.ref?","agents[].fields[].options[]?.context?","agents[].wired?","agents[].models?.shown","agents[].models?.listed","agents[].drift?","agents[].cliMissing?","clients[].id","settings","served","notice?","connected?.how"],
   tags=[{"file":G+"api.go","tags":["agents","clients","profiles","settings","served","notice","connected","fields","key","label","value","options","wired","drift","cliMissing","path"]},{"file":"internal/agent/agent.go","tags":["value","label","note","icon","icons","group","ref","context"]},{"file":G+"agent_models.go","tags":["shown","listed","by","names"]},{"file":"internal/agent/applied.go","tags":["how","field","value"]}]),
 R("POST","/api/set",G+"api.go", req=["agent","field","value"], res=["<stateJSON>","notice?"], note="untagged struct{ Agent, Field, Value string }; this is how an agent's model is switched"),
 R("POST","/api/agents/rescan",G+"api.go", res=["<stateJSON>"]),
 R("POST","/api/agents/{action}/{id}",G+"api.go", actions=AGENT_ACTIONS, res=["<stateJSON>","notice?","connected?"]),
 # Agent 页对齐官方（feat/parity-gaps）：命令行程序版本与更新、断开预览、方案
 R("GET","/api/agents/cli",G+"api.go", res=["agents.<id>.version?","agents.<id>.latest?","agents.<id>.via?","agents.<id>.command?","agents.<id>.update?","agents.<id>.app?","agents.<id>.admin?","agents.<id>.path?","agents.<id>.offPath?","agents.<id>.inDesktop?","agents.<id>.desktopVersion?","pending"],
   tags=[{"file":"internal/agent/cliupdate.go","tags":["version","latest","via","command","update","app","admin","path","offPath","inDesktop","desktopVersion"]}],
   contains=['clis, pending := agent.CLIs(3 * time.Second)','writeJSON(rw, map[string]any{"agents": clis, "pending": pending})'],
   note="pending: some still being asked; ask again in a few seconds (the page retries up to 3 times, 4 s apart)"),
 R("POST","/api/agents/cli/{id}",G+"api.go", res=["<agent.CLI>"],
   contains=['c, err := a.UpdateCLI()', {"file":"internal/agent/cliupdate.go","contains":["var updateTimeout = 10 * time.Minute","is already being updated"]}],
   note="updates the agent's CLI the way it was installed (npm/bun/pnpm/brew/self); up to 10 min; 400 {error} says why not"),
 R("GET","/api/agents/preview/{id}",G+"api.go", res=["changes[].path","changes[].removed?","changes[].created?","changes[].lines[].op","changes[].lines[].text","changes[].lines[].was?","revision?","error?"],
   tags=[{"file":"internal/agent/preview.go","tags":["path","removed","created","lines","op","text","was"]}],
   contains=['writeJSON(rw, map[string]any{"changes": plan.Preview(), "revision": plan.Revision(a.ID)})'],
   note="what disconnecting changes; a native agent (a.native) needs a revision or it can't be disconnected; error is 200 with {error}"),
 R("POST","/api/profile/{action}",G+"api.go", actions=["save","use","delete"], req=["name"], res=["<stateJSON>","profiles[].name","profiles[].summary","profiles[].agents[].fields[].label","profiles[].inUse?","changed"],
   tags=[{"file":G+"api.go","tags":["name","summary","library","agents","inUse","changed"]},{"file":"internal/profile/details.go","tags":["id","name","icon","fields","key","label","value","hidden","follows"]}],
   note="untagged struct{ Name string }; save overwrites a profile of that name with the setup now"),
 # Agent 页的上移 / 下移 / 隐藏 / 显示（feat/parity-gaps2）：magpie 自己的设置，不碰 Agent 的文件
 R("POST","/api/agents/arrange",G+"api.go", req=["order","hidden","shown"], res=["<settingsJSON>"],
   contains=["var in struct{ Order, Hidden, Shown []string }", "s.AgentOrder, s.AgentsHidden, s.AgentsShown = in.Order, in.Hidden, in.Shown"],
   note="untagged struct; the whole arrangement each time; shown is always [] from the web page now"),
 R("GET","/api/agent-models/{id}",G+"agent_models.go", res=["models[].id","models[].name","models[].group","models[].icon?","models[].icons?","models[].logo?","models[].context?","models[].hidden?","models[].inUse?","models[].own?","ordered","only","own","ownHidden"],
   tags=[{"file":G+"agent_models.go","tags":["id","name","group","icon","icons","logo","context","hidden","inUse","own","shown","listed","by","names","n"]}]),
 R("POST","/api/agent-models/{id}",G+"agent_models.go", req=["hidden?","shown?","order?","only?","ownHidden?"], res=["models[]","count?","only?","ordered?","ownHidden?"], note="untagged struct; send exactly one of the fields",
   contains=['writeJSON(rw, map[string]any{"models": agentModelList(a), "count": modelCount(id), "only": only})', "hidden = slices.DeleteFunc(slices.Clone(hidden), func(s string) bool { return used[s] || keptID[s] || every[s] })"]),
 R("GET","/api/providers",G+"providers.go", res=PROVIDER_RES, tags=PROVIDER_TAGS, note="query ?wait, ?last=1"),
 R("POST","/api/provider/{action}",G+"providers.go", actions=PROV_ACTIONS, req=["id","<provider.Provider fields>"]+PROV_REQ_TAGS, res=["<providersJSON>","key (action key)","results (test/detect)","provider (test/models)","count (models)","dropped? (models)","models[].id (list)","ok,amount,error? (balance)","providers[].modelTest?"],
   tags=[{"file":G+"providers.go","tags":PROV_REQ_TAGS+["results","provider","count","dropped","modelTest"]},{"file":"internal/provider/test.go","tags":["account","protocol","ok","status","ms","model","error"]}],
   # 「测试模型」：test:[ids] 逐个模型测（一次最多 3 分钟），teststop {run} 停止（feat/parity-gaps2）
   contains=['rs := p.TestModels(ctx, req.Test)', 'writeJSON(rw, map[string]any{"results": rs})', "testRuns.Store(req.Run, stop)", "rw.WriteHeader(http.StatusNoContent)"]),
 R("POST","/api/providers/arrange",G+"providers.go", req=["order"], res=["<providersJSON>"]),
 R("POST","/api/keys/{action}",G+"providers.go", actions=KEYS_ACTIONS, req=["id","key","name","ref","refs","protocol","weight","plan"], res=["<providersJSON>","moved?","added?","had?","removed?"], note="untagged struct"),
 R("POST","/api/settings/disabled-models",G+"api.go", req=["models"], res=["<settingsJSON>"], contains=["var in struct{ Models []string }", "provider.SetDisabledModels(in.Models)"],
   note="the list sent whole; each an id or a glob such as *fable*"),
 R("GET","/api/groups",G+"groups.go", res=["groups[].id","groups[].name","groups[].members","groups[].routing?","groups[].affinity?","groups[].pick?","groups[].disabled?","groups[].hidden?","groups[].ready","groups[].memberInfo[].id","groups[].memberInfo[].ready","groups[].memberInfo[].provider?","groups[].memberInfo[].name?","groups[].memberInfo[].model?","groups[].memberInfo[].on","groups[].picked?","groups[].ref","groups[].sink?","groups[].firstToken?","groups[].patience?","groups[].off?","groups[].weights?","groups[].fast?","groups[].match?","groups[].matched?","groups[].unlists?","groups[].rules?","groups[].classifier?","groups[].patterns[].pattern","groups[].patterns[].models","groups[].memberInfo[].of?","groups[].memberInfo[].effort?","groups[].memberInfo[].group?","groups[].memberInfo[].providerOff?","groups[].memberInfo[].canFast?","groups[].memberInfo[].context?","groups[].memberInfo[].images?","groups[].memberInfo[].imagesUnknown?","pools[].provider","pools[].name","pools[].kind","pools[].who","pools[].routing","pools[].affinity","models[].id","models[].name","models[].provider","models[].providerName","found","skip","templates[].kind","moved?","shared?","imported?"],
   tags=[{"file":G+"groups.go","tags":["groups","models","pools","deciders","found","skip","skippable","moved","templates","clock","shared","imported","ready","memberInfo","holds","offers","picked","patterns","ref","provider","providerName","on","from","order","ids","kind","text","who","sink","protocol","group","providerOff","of","effort","canFast","context","images","imagesUnknown","classifierFailed"]},{"file":"internal/provider/group.go","tags":["id","name","members","routing","affinity","pick","disabled","hidden","off","weights","sink","firstToken","patience","fast","match","matched","placed","unlists","rules","classifier","auto"]},{"file":"internal/provider/groupmatch.go","tags":["pattern","models"]}]),
 R("POST","/api/groups/{action}",G+"groups.go", actions=GROUP_ACTIONS, req=["id","name","members","placed?","routing?","affinity?","sink?","off?","weights?","fast?","firstToken?","patience?","unlists?","pick?","from?","on?","skip?","order?","ids?","kind?","text?"], res=["<groupsJSON>"]),
 R("GET","/api/model-speeds",G+"speeds.go", res=[], tags=[{"file":G+"speeds.go","tags":["ttft","tps","n"]}],
   note="map provider/model → {ttft ms?, tps?, n}; the Routing page shows each group member's speed"),
 R("GET","/api/gateway/trace",G+"trace.go", res=["seq","routes[].id","routes[].seq","routes[].agent","routes[].model","routes[].provider","routes[].order[].id","routes[].order[].provider","routes[].order[].name","routes[].order[].kind","routes[].order[].model","routes[].order[].routing","routes[].order[].used","routes[].tries[].id","routes[].tries[].start","routes[].tries[].done","routes[].done","routes[].cost","routes[].priced","totals.requests","totals.rerouted","totals.errors","mine","now"],
   tags=[{"file":"internal/gateway/trace.go","tags":["seq","id","time","agent","model","provider","group","order","tries","done","status","error","ms","ttft","tokens","out","kind","name","routing","members","who","plan","fixed","fast","fallback","known","used","balance","unit","free","rest","unlisted","window","credits","usedRenews","renews","start","fail","again","routes","totals","ids","requests","rerouted","errors"]},
         {"file":G+"trace.go","tags":["mine","now","routes","sessionTitle","cost","priced"]},{"file":"internal/gateway/routing.go","tags":["why","status","until"]}],
   note="query ?after=<seq>[&wait=1] (long poll ≤25 s); the live Routing stage. Gateway /v1/magpie/trace is loopback-only"),
 R("GET","/api/caller-keys",G+"caller_keys.go", res=["keys[].id","keys[].name","keys[].off?","keys[].lan?","keys[].masked?","keys[].limit?.period","keys[].limit?.cost?","keys[].limit?.tokens?","keys[].moreLimits?","keys[].models?","keys[].accounts?","keys[].readOnly?","keys[].expires?","keys[].used?.reset","keys[].used?.costLeft","keys[].used?.tokensLeft","keys[].used?.spent","keys[].usedAll?","accountNames",
        # 第二轮（feat/parity-gaps2）：限额编辑、可用模型 / 账号、可看额度
        "keys[].quotas?","keys[].limit?.days?","keys[].limit?.hours?","keys[].limit?.cacheReads?","keys[].moreLimits[]?.period",
        "keys[].usedAll[]?.period","keys[].usedAll[]?.start","keys[].usedAll[]?.reset","keys[].usedAll[]?.tokens","keys[].usedAll[]?.cost","keys[].usedAll[]?.tokenLimit?","keys[].usedAll[]?.costLimit?","keys[].usedAll[]?.tokensLeft","keys[].usedAll[]?.costLeft","keys[].usedAll[]?.spent","keys[].usedAll[]?.inFlight?","keys[].usedAll[]?.unpriced?"],
   tags=[{"file":"internal/access/access.go","tags":["id","name","off","lan","secret","masked","limit","moreLimits","models","accounts","quotas","readOnly","expires","issuer","issues","key","index"]},{"file":"internal/access/limit.go","tags":["period","days","hours","tokens","cost","cacheReads","since"]},{"file":"internal/budget/budget.go","tags":["period","start","reset","calls","tokens","cost","tokenLimit","costLimit","tokensLeft","costLeft","spent","days","hours","unpriced","inFlight"]},{"file":G+"caller_keys.go","tags":["used","usedAll"]}]),
 R("GET","/api/caller-keys/models",G+"caller_keys.go", res=["models[].id","models[].name","models[].provider?","models[].providerName?","models[].group?","accounts[].id","accounts[].account?","accounts[].key?","accounts[].plan?"], tags=[{"file":G+"caller_keys.go","tags":["id","name","provider","providerName","group","account","key","plan"]}]),
 R("POST","/api/caller-keys/{action}",G+"caller_keys.go", actions=CK_ACTIONS, req=["key","name","limit?","index?","models?","accounts?","quotas?","readOnly?","issues?","secret?"], res=["keys","accountNames","secret"], note="actions are cases in internal/access/access.go Update(); limit-key: index one past the last adds a limit (max 5), a null limit there removes that one, no index = the key's only limit",
   contains=[{"file":"internal/access/limit.go","contains":["const MaxLimits = 5"]}]),
 R("POST","/api/settings/lan",G+"api.go", req=["on","newKey"], res=["<settingsJSON>","rekeyed?"], note="untagged struct{ On, NewKey bool }"),
 R("POST","/api/settings/port",G+"api.go", req=["port"], res=["settings","port.port","port.moved?","port.error?"], tags=[{"file":G+"port.go","tags":["port","moved","error"]}]),
 R("POST","/api/signin",G+"providers.go", req=["agent","site?","proxy?","user?"], res=["id","agent","url","code?","state","pasteCallback?","user?","error?","openError?","linkOnly?"], tags=[{"file":"internal/provider/signin.go","tags":["id","agent","url","code","state","pasteCallback","user","error"]}], note="WKWebView flow; listed for reference"),
 R("GET","/api/signin/{id}",G+"providers.go", res=["<SignInState>"]),
 R("POST","/api/backup/import",G+"backup.go", req=["data","pass","agents","library?"], note="WKWebView flow; listed for reference"),
 R("GET","/api/usage/quotas",G+"usage.go", note="duplicates gateway /v1/magpie/*; reference only"),
 # ---- Agent 会话记录（管理 → Agent 会话记录）
 R("GET","/api/sessions",G+"sessions.go", res=SESSION_ROW("sessions[].")+["sessions[].name","sessions[].icon","terminal","dirs"],
   tags=SESSION_TAGS+[{"file":"internal/sessions/sessions.go","tags":["app","resume"]}], note="every agent's sessions merged, newest first; 用量 › 会话 lists the ones at work in the range (stats.keys) from it; 会话记录 lists per agent via /api/sessions/manage"),
 R("GET","/api/sessions/manage",G+"sessions_manage.go",
   res=["agents[].agent","agents[].count","agents[].deletable","agents[].name","agents[].icon","agent"]+SESSION_ROW("sessions[].")+["sessions[].size","sessions[].messages","sessions[].files","sessions[].deletable","sessions[].pending?","trash","trashDir","recording","recorded","reads.asked","reads.all","reads.found[].agent","reads.found[].name","reads.found[].on"],
   tags=SESSION_TAGS+[{"file":G+"sessions_manage.go","tags":["agents","agent","sessions","terminal","trash","trashDir","home","recording","recorded","reads"]},{"file":"internal/sessions/manage.go","tags":["agent","count","deletable","size","messages","files","pending","key","deleted"]},{"file":G+"sessions_reads.go","tags":["asked","all","found","agent","name","on"]}],
   note="?agent= picks the agent listed (else the one with the most sessions); fresh installs read no agent until POST /api/sessions/reads"),
 R("GET","/api/sessions/transcript",G+"sessions.go", req=["?agent","?id","?sub"], res=["parts[].role","parts[].kind","parts[].text","parts[].name?","parts[].cut?","parts[].model?","cut?"],
   tags=[{"file":"internal/sessions/transcript.go","tags":["parts","cut"]},{"file":"internal/sessions/content.go","tags":["role","kind","name","text","cut","model"]}], note="400 {error} for an unknown session or an agent whose conversations can't be read"),
 R("GET","/api/sessions/search",G+"sessions_manage.go", req=["?agent","?q (>=2 runes)"], res=["hits[].id","hits[].role","hits[].kind","hits[].before","hits[].match","hits[].after","searched","total","cut?","unread?"],
   tags=[{"file":G+"sessions_manage.go","tags":["hits","searched","total","cut","unread","id"]},{"file":"internal/sessions/search.go","tags":["role","kind","before","match","after"]}]),
 R("GET","/api/sessions/markdown",G+"sessions.go", req=["?agent","?id"], res=["<text/markdown body; Content-Disposition attachment filename>"], note="the app shares this file through the iOS share sheet"),
 # ---- 用量 › 请求（热力图、请求内容）、会话、上下文
 R("GET","/api/usage/heatmap",G+"usage.go", req=["?the request log's filters (no period/day)"], res=["from","to","days[].date","days[].calls","days[].tokens","days[].cost","days[].unpriced?"],
   tags=[{"file":"internal/usage/heatmap.go","tags":["from","to","days","date","calls","tokens","cost","unpriced"]}],
   contains=["usageapi.HeatmapContext(r.Context(), ledgerFilter(r))"], note="the last 53 weeks, a day each, only days with calls listed"),
 R("GET","/api/usage/requests/content",G+"usage.go", req=["?agent","?session","?from (RFC3339)","?to (RFC3339)","?at?"], res=["found","why?","model?","input[].role","input[].kind","input[].text","input[].name?","input[].cut?","output[]","cut?"],
   tags=[{"file":G+"usage.go","tags":["found","why","model"]},{"file":"internal/sessions/content.go","tags":["input","output","cut","role","kind","name","text","model"]}],
   contains=['out.Why = "session"', 'out.Why, out.Readers, out.Sessions = "agent", contentReaders(), sessions.HasTranscript(agent)', 'out.Why = "missing"', 'out.Why = "read"', 'for _, id := range sessions.ContentAgents() {'],
   note="what was said in one request, read from the agent's session file; 400 when from/to aren't times"),
 R("GET","/api/usage/requests.csv",G+"usage.go", req=["?the request log's period and filters"], res=["<text/csv body; Content-Disposition attachment filename>"],
   contains=['usage.WriteCSV(rw, rows)', 'csvStamp(p, q.Get("day"), now)'], note="every row the filters keep, all pages; the app shares the file through the iOS share sheet (POST /api/usage/requests/export saves it in the Mac's Downloads instead)"),
 R("GET","/api/sessions/stats",G+"sessions.go", req=["?days (0 = all)"], res=["from","to","days[].date","days[].usage[].agent","days[].usage[].cwd","days[].usage[].model","days[].usage[].input","days[].usage[].output","days[].usage[].cache_read","days[].usage[].cache_write","days[].usage[].cost","days[].usage[].priced","days[].active[].agent","days[].active[].cwd","days[].active[].seconds","days[].active[].hours?","keys","agents{id:name}"],
   tags=[{"file":"internal/sessions/stats.go","tags":["from","to","days","keys","date","usage","active","agent","cwd","model","cost","priced","seconds","hours"]},{"file":"internal/sessions/sessions.go","tags":["input","output","cache_read","cache_write"]}],
   contains=['text(`,"keys":`)', 'text(`,"agents":`)', 'r.Header.Get("X-Magpie-Had") == t.tag'],
   note="days null when nothing; a request with X-Magpie-Had equal to the last X-Magpie-Tag gets an empty 200 with X-Magpie-Same: 1 (the app never sends it)"),
 R("GET","/api/sessions/overview",G+"sessions.go", req=["?days","?agent","?model","?cwd"], res=["count","median","p90","days[]","messages[]","output[]","top.tokens[]","top.cost[]","top.active[]","top.*[].key","top.*[].agent","top.*[].id","top.*[].cwd","top.*[].title","top.*[].last","top.*[].cost","top.*[].active","top.*[].models[]","shape.messages|minutes|autonomy.edges|counts|total","tools.calls","tools.sessions","tools.top[].name","tools.top[].category?","tools.top[].calls","tools.top[].sessions","tools.categories[]","tools.weeks[].start","tools.weeks[].calls","skills.calls","skills.count","skills.top[].name","skills.top[].calls","skills.top[].sessions","skills.top[].last","skills.top[].agents","skills.top[].projects[]"],
   tags=[{"file":"internal/sessions/stats.go","tags":["count","median","p90","days","top","messages","output","shape","tools","skills","edges","counts","total","calls","sessions","categories","weeks","start","name","category","last","agents","projects","key","agent","id","cwd","title","active","models","prompts","replies","tool_calls"]}],
   contains=['st.Overview(agentID, model, cwd, 8)'], note="top: the 8 sessions that spent the most each way"),
 R("GET","/api/context",G+"context.go", req=["?days (1..30, else 7)"], res=["days","agents[].agent","agents[].requests","agents[].sessions","agents[].errors","agents[].calls","agents[].median","agents[].p90","agents[].baseline","agents[].window","agents[].cache","agents[].growth","agents[].peakFill","agents[].compacts","agents[].shares{kind:share}","agents[].mcp","agents[].score","agents[].scores[].key","agents[].scores[].points","agents[].scores[].most","agents[].tags[].key","agents[].tags[].tone","agents[].tags[].value?","agents[].models[]","agents[].latestId","agents[].latestTime","agents[].clients?","sessions[].agent","sessions[].key","sessions[].title?","sessions[].model","sessions[].first","sessions[].last","sessions[].requests","sessions[].peak","sessions[].window","sessions[].compacts?","sessions[].latest?.window?","sessions[].latest?.tokens","sessions[].latest?.counted?","sessions[].latest?.held?","sessions[].latest?.turns?","sessions[].latest?.parts[].kind","sessions[].latest?.parts[].tokens","sessions[].latest?.parts[].items[]?.name","sessions[].latest?.parts[].items[]?.tag?","sessions[].latest?.parts[].items[]?.n?","sessions[].latest?.parts[].items[]?.tokens","sessions[].latestId","sessions[].points[].id","sessions[].points[].time","sessions[].points[].tokens","sessions[].points[].window?","sessions[].points[].cache?","sessions[].points[].cache_unknown?"],
   tags=[{"file":G+"context.go","tags":["days","agents","sessions","agent","requests","errors","calls","median","p90","baseline","window","cache","growth","peakFill","compacts","shares","mcp","score","scores","tags","models","latestId","latestTime","clients","key","points","most","tone","value","title","model","first","last","peak","latest","id","time","tokens","cache_unknown"]},
         {"file":"internal/gateway/prompt.go","tags":["window","tokens","counted","held","turns","parts","kind","items","name","tag","n"]}],
   contains=['days <= 0 || days > 30', 'scriptsAgent = "scripts"'], note="agents' prompts as the gateway read them; part kinds system|tools|skills|memory|files|results|chat"),
 R("POST","/api/sessions/export",G+"sessions.go", req=["?agent","?id"], res=["path"], note="saves the same Markdown into the host's Downloads folder; untagged map {path}"),
 R("POST","/api/sessions/delete",G+"sessions_manage.go", req=["agent","ids"], res=["deleted","refused[].id","refused[].error","refused[].active"],
   tags=[{"file":G+"sessions_manage.go","tags":["agent","ids","deleted","refused","id","error","active"]}], note="moves into magpie's trash; a session written to in the last minute is refused with active=true"),
 # 会话回收站（feat/parity-gaps）：manage 回答里的 trash[]，恢复与彻底删除
 R("POST","/api/sessions/restore",G+"sessions_manage.go", req=["key"], res=["agent","id","title"],
   contains=['Key string `json:"key"`','t, err := sessions.Restore(in.Key)','writeJSON(rw, map[string]string{"agent": t.Agent, "id": t.ID, "title": cmp.Or(t.Title, t.ID)})',
             {"file":"internal/sessions/manage.go","contains":['Key     string    `json:"key"`','Deleted time.Time `json:"deleted"`']}],
   note="key = trash[].key from GET /api/sessions/manage (<agent>/<name>)"),
 R("POST","/api/sessions/purge",G+"sessions_manage.go", req=["keys","all?"], res=["purged","refused[].key","refused[].error"],
   contains=['Keys []string `json:"keys"`','All  bool     `json:"all"`','Purged  []string  `json:"purged"`','Refused []refused `json:"refused"`'],
   note="erases trashed sessions for good; all = every one in the trash"),
 R("POST","/api/sessions/reads",G+"sessions_reads.go", req=["all?","agents"], res=["asked","all","found[].agent","found[].name","found[].on"],
   tags=[{"file":G+"sessions_reads.go","tags":["all","agents","asked","found","on"]}]),

 # 「管理 › 插件」（PR feat/plugins）
 R("GET","/api/plugins",G+"plugins.go", res=PLUGINS_RES, tags=PLUGINS_TAGS),
 R("POST","/api/plugins/{op}",G+"plugins.go", actions=PLUGIN_OPS, req=["spec","off?","options?","provider?"], res=["<pluginsJSON>"],
   note="untagged struct{ Spec string; Off bool; Options map[string]any; Provider string }; options replaces the whole map; add/update/upgrade may take minutes (Bun download, npm install)"),
 R("POST","/api/plugins/check",G+"plugins.go", res=["at","plugins[].spec","plugins[].package","plugins[].version","plugins[].status","plugins[].latest?","plugins[].why?","plugins[].error?","plugins[].head?","plugins[].limited?.until?","plugins[].limited?.token?","state"],
   tags=[{"file":"internal/plugin/updates.go","tags":["at","plugins","spec","package","version","latest","status","commit","head","why","error","limited","auto","until","token"]}], note="asks npm now; installs nothing"),
 # 插件页对齐官方：发现页的 GitHub 区、npm 回答、git 提交、npm 搜索、README、国内镜像、npm 源（feat/plugins-parity）
 R("GET","/api/plugins/github",G+"plugins.go", req=["?again"], res=["repos[].spec","repos[].repo","repos[].url","repos[].owner","repos[].description?","repos[].stars","repos[].license?","repos[].pkgLicense?","repos[].pushed","repos[].package?","repos[].version?","repos[].kind?","repos[].icon?","topic","error?","missing?","why?"],
   tags=[{"file":"internal/plugin/github.go","tags":["spec","repo","url","owner","description","stars","license","pkgLicense","pushed","package","version","kind","icon"]}],
   contains=['r.URL.Query().Get("again")','out := map[string]any{"repos": repos, "topic": plugin.Topic}','out["error"], out["missing"] = m.Why.Error(), m.Missing','out["why"] = w'],
   note="repositories tagged magpie-plugin (unreviewed); error/why/missing say why the list isn't GitHub's whole answer (why: slow|limited)"),
 R("GET","/api/plugins/npm",G+"plugins.go", req=["?names"], res=["npm.<package>.version?","npm.<package>.description?","npm.<package>.publisher?","npm.<package>.license?","npm.<package>.homepage?","npm.<package>.repository?","npm.<package>.weekly","npm.<package>.icon?"],
   tags=[NPM_TAGS], contains=['r.URL.Query().Get("names")','len(names) < 100','out := map[string]any{"npm": info}'], note="names comma-separated, at most 100; a package npm said nothing of is left out"),
 R("GET","/api/plugins/git",G+"plugins.go", res=["heads.<spec>"], contains=['writeJSON(rw, map[string]any{"heads": plugin.GitHeads(ctx)})'], note="the commit each installed git plugin's repository is at now (short sha)"),
 R("GET","/api/plugins/search",G+"plugins.go", req=["?q"], res=["hits[].package","hits[].version?","hits[].description?","hits[].publisher?","hits[].weekly"],
   tags=[{"file":"internal/plugin/market.go","tags":["package"]}, NPM_TAGS], contains=['plugin.Search(r.Context(), r.URL.Query().Get("q"))','writeJSON(rw, map[string]any{"hits": hits})']),
 R("GET","/api/plugins/page",G+"plugins.go", req=["?name"], res=["readme","updated"], tags=[{"file":"internal/plugin/market.go","tags":["readme","updated"]}],
   contains=['plugin.ReadmeIn(r.Context(), r.URL.Query().Get("name"), r.URL.Query().Get("lang"))'], note="README as markdown; updated is RFC3339 (0001-... = unknown)"),
 R("POST","/api/plugins/mirror",G+"plugins.go", req=["on"], res=["mirror"], contains=['var in struct{ On bool }','writeJSON(rw, map[string]bool{"mirror": in.On})'], note="China mirrors switch"),
 R("POST","/api/plugins/registry",G+"plugins.go", req=["url"], res=["registry.url","registry.from","registry.var?","registry.path?"],
   tags=[{"file":"internal/plugin/registry.go","tags":["url","from","var","path"]}], contains=['var in struct{ URL string }','plugin.SetRegistry(in.URL)','writeJSON(rw, map[string]any{"registry": registryJSON()})'],
   note="untagged struct{ URL string }; empty = none of magpie's own; from: magpie|env|shell|bunfig|npmrc|china|default"),
 R("GET","/api/plugins/builtin",G+"builtins.go", res=["<[]builtinJSON>"],
   tags=[{"file":G+"builtins.go","tags":["id","name","sub","on","chosen","source","state","why","inUse","use","parts","schema","config","broken"]},{"file":"internal/pluginrt/schema.go","tags":["type","properties","x-order","title","description","enum","minimum","maximum","default"]}],
   note="a JSON array; each: id, name (English), sub, on, chosen, state (off|pending|active|failed|disposed), inUse, schema?, config?"),
 R("POST","/api/plugins/builtin",G+"builtins.go", req=["id","on?","config?"], res=["<[]builtinJSON>"], note="exactly one of on / config; config is merged after schema validation; one in use is refused off"),
 R("GET","/api/plugins/listings",G+"plugins.go", res=["listings[].package","listings[].name","listings[].kind?","listings[].summary?","listings[].npm?"],
   tags=[{"file":"internal/plugin/market.go","tags":["package","name","icon","providers","community","replaces","kind","summary","version","description","weekly"]}]),
 R("GET","/api/plugins/agents",G+"plugins.go", res=["<[]string>"], note="names of agent plugins in the market that are not installed"),
 R("GET","/api/plugin-pages",G+"pluginpage.go", res=["<[]pluginPage>"],
   tags=[{"file":G+"pluginpage.go","tags":["spec","name","key","title","titles","url","icon","replaces","reads","slot"]}],
   note="a JSON array; open a page in the web shell as /?view=<key> (the page file itself expects the window's bridge)"),
 R("GET","/api/plugin-panels",G+"pluginpage.go", res=["<[]pluginPanel>"]),

 # 「更多 › 资源库」（官方 Library：指令 / MCP 服务器 / 技能 / Hooks / 子代理 / RTK，feat/library）
 R("GET","/api/library",G+"library.go", req=["?glance"], res=LIB_RES, tags=LIB_TAGS,
   contains=['r.URL.Query().Get("glance") == "1"','Home   string          `json:"home"`','Problems []library.Problem `json:"problems,omitempty"`'],
   note="glance=1 leaves out foundSkills and each skill's behind (partial: true); the page reads it first, then the whole"),
 R("POST","/api/library/{what}/{action}",G+"library.go", actions=LIB_ACTIONS,
   req=["name?","old?","agents?","names?","source?","paths?","server?","hook?","subagent?","agent?","id?","values?","on?","how?","replace?","texts?","extra?","activate?","create?.id","create?.name","create?.file?","rename?.id","rename?.name","remove?","rewrite?"],
   res=["<libraryJSON>","part?","instructions?"],
   contains=['Agents []string `json:"agents"`','library.InstructionsChange','switch r.PathValue("what") + "/" + r.PathValue("action")','if r.PathValue("what") == "instructions"',
     {"file":"internal/library/instructions.go","contains":['Texts     map[string]*string  `json:"texts,omitempty"`','Activate  string              `json:"activate,omitempty"`','Create    *InstrSet           `json:"create,omitempty"`','Rename    *InstrSet           `json:"rename,omitempty"`','Remove    string              `json:"remove,omitempty"`','Rewrite []string `json:"rewrite,omitempty"`','Extra  map[string]*string `json:"extra,omitempty"`']}],
   note="untagged struct (Go matches name/agents/names/… case-insensitively); answers the whole page, except instructions/* which answer {part:\"instructions\", instructions, result, problems}; a server/hook/subagent save replaces the whole item; skills/update with replace:true replaces local edits (kept in backups)"),
 R("GET","/api/library/skill",G+"library.go", req=["?name"], res=["text","path"], contains=['library.ReadSkillFile(r.URL.Query().Get("name"), r.URL.Query().Get("file"))']),
 R("POST","/api/library/skills/check",G+"library.go", res=["<libraryJSON>"], contains=['library.CheckSkillsUpdating()'], note="asks GitHub / git remotes; each skill gets check.status current|update|unknown|gone"),
 R("POST","/api/library/skills/regroup",G+"library.go", res=["<libraryJSON>","regrouped"], contains=['Regrouped int `json:"regrouped"`']),
 R("POST","/api/library/skills/probe",G+"library.go", req=["source"], res=["source","kind","candidates[].path","candidates[].name","candidates[].description","candidates[].have","candidates[].as?","left[]?.path","left[]?.size"],
   tags=[{"file":"internal/library/skills.go","tags":["source","kind","candidates","left","path","name","description","have","as"]},{"file":"internal/library/skilltree.go","tags":["path","size"]}],
   contains=['var in struct{ Source, Job string }','library.ProbeSkillsCtx(ctx, in.Source)']),
 R("GET","/api/library/market/servers",G+"library.go", req=["?q"], res=["items[].id","items[].name","items[].title","items[].description","items[].publisher?","items[].icon?","items[].homepage?","items[].transport","items[].runs?","items[].signIn?","items[].featured?","items[].unready?","items[].inputs[].key","items[].inputs[].where","items[].inputs[].label","items[].inputs[].secret?","items[].inputs[].required?","items[].have?","error?","failed?","cause?","custom?"],
   tags=[{"file":"internal/library/market.go","tags":["id","name","title","description","publisher","icon","homepage","transport","runs","signIn","featured","optIn","inputs","have","key","where","label","placeholder","secret","required"]},{"file":G+"library.go","tags":["items","error","custom","failed","cause"]}]),
 R("GET","/api/library/market/skills",G+"library.go", req=["?q"], res=["items[].id","items[].source","items[].skillId","items[].name","items[].installs","items[].official?","items[].icon","items[].description?","items[].have?","error?","failed?","cause?"],
   tags=[{"file":"internal/library/market.go","tags":["id","source","skillId","name","installs","official","featured","icon","description","have"]}]),
 R("POST","/api/library/market/about",G+"library.go", req=["ids"], res=["<id>: description"], contains=['var in struct{ IDs []string }','in.IDs = in.IDs[:60]']),
 R("POST","/api/library/mcp/check",G+"library.go", req=["names","fresh"], res=["servers.<name>.state","servers.<name>.tools","servers.<name>.toolList[]?.name","servers.<name>.why?","servers.<name>.code?","servers.<name>.detail?","servers.<name>.oauth?","servers.<name>.agentSignIn?","servers.<name>.step?","servers.<name>.waited?","servers.<name>.at"],
   tags=[{"file":"internal/library/mcp_check.go","tags":["state","tools","toolList","why","code","detail","oauth","signIn","agentSignIn","step","waited","checked","at","name","description"]}],
   contains=['Names []string','Fresh bool','writeJSON(rw, map[string]any{"servers": m})']),
 R("POST","/api/library/mcp/config",G+"library.go", req=["agent","names"], res=["file","text","skipped?"],
   tags=[{"file":"internal/library/mcp_copy.go","tags":["file","text","skipped"]}], contains=['library.ConfigOfServers(in.Agent, in.Names)'], note="nothing is written; the text to paste into a project"),
 R("POST","/api/library/mcp-signout",G+"library.go", req=["name"], res=["<libraryJSON>"], contains=['library.SignOutServer(in.Name)']),
 R("GET","/api/library/rtk",G+"library.go", res=RTK_RES, tags=RTK_TAGS, note="waits up to 3 s for the latest release"),
 R("POST","/api/library/rtk",G+"library.go", req=["agent","on"], res=["<rtkView>"], contains=['library.SetRTK(in.Agent, in.On)']),
 R("POST","/api/library/rtk/upgrade",G+"library.go", res=["<rtkView>"], contains=['library.UpgradeRTK()']),
 R("POST","/api/library/rtk/path",G+"library.go", res=["<rtkView>"], contains=['library.PathRTK()']),
 R("POST","/api/library/rtk/install",G+"library.go", req=["distro?"], res=["<rtkView>"], contains=['library.InstallRTK()'], note="{} or no body: this computer"),
 R("POST","/api/settings/plugin-option",G+"api.go", req=["provider","key","on"], res=["<settingsJSON>"], note="untagged struct{ Provider, Key string; On bool }; provider = the plugin's own provider id (pid)"),
]
contract = {
 "magpieCommit": "207072bc",
 "magpieVersion": "v0.1.7134",
 "doc": "spec/web-api.md",
 "auth": {"query": "k", "cookie": "magpie_web_<listenPort>", "cookieAnchors": [
     {"file": G+"web.go", "contains": ['q.Has("k")', 'webGuard("magpie_web_"+port', 'SameSite: http.SameSiteLaxMode', 'webSignInPath = "/_magpie/sign-in"', 'http.StatusSeeOther']},
     {"file": G+"api.go", "contains": ['func fail(rw http.ResponseWriter, err error)', 'out := map[string]string{"error": err.Error()}', 'Version string `json:"version"`', 'return noFramedAPI(held(mux))']}],
   "defaultWebAddr": {"file": "internal/cli/web_cli.go", "contains": ['const webAddr = "127.0.0.1:3430"']},
   "defaultGatewayAddr": {"file": "internal/gateway/gateway.go", "contains": ['const DefaultAddr = "127.0.0.1:3425"']}},
 "routes": routes,
}
if __name__ == "__main__":
    out = os.path.join(HERE, "web-contract.json")
    if "--check" not in sys.argv:
        json.dump(contract, open(out, "w"), indent=1); print("wrote", out, len(routes), "routes")
    root = sys.argv[sys.argv.index("--check")+1] if "--check" in sys.argv else None
    if root:
        c = json.load(open(out)); bad = []
        rd = lambda f: open(os.path.join(root, f), encoding="utf-8").read()
        for a in c["auth"]["cookieAnchors"] + [c["auth"]["defaultWebAddr"], c["auth"]["defaultGatewayAddr"]]:
            s = rd(a["file"])
            bad += [f'{a["file"]}: missing {x!r}' for x in a["contains"] if x not in s]
        for r in c["routes"]:
            s = rd(r["source"])
            if r["anchor"] not in s: bad.append(f'{r["source"]}: route gone {r["anchor"]}')
            src = s + (rd("internal/access/access.go") if r["path"] == "/api/caller-keys/{action}" else "")
            for a in r["actions"]:
                if not re.search(r'(case [^\n]*|== )"%s"' % re.escape(a), src): bad.append(f'{r["path"]}: action gone {a}')
            for snippet in r.get("contains", []):
                if isinstance(snippet, dict):
                    other = rd(snippet["file"])
                    bad += [f'{snippet["file"]}: {r["path"]} relies on {x!r}, gone' for x in snippet["contains"] if x not in other]
                elif snippet not in s: bad.append(f'{r["source"]}: {r["path"]} relies on {snippet!r}, gone')
            for t in r.get("goTags", []):
                s2 = rd(t["file"])
                for tag in t["tags"]:
                    if not re.search(r'json:"%s[,"]' % re.escape(tag), s2): bad.append(f'{t["file"]}: json tag gone {tag} ({r["path"]})')
        print("\n".join(bad) if bad else "contract OK"); sys.exit(1 if bad else 0)
