module("luci.controller.web.scpanel", package.seeall)
function index()
 entry({"web","scpanel"},call("page"),"ShellCrash",90)
 for _,name in ipairs({"panel","asset","read","control"}) do
  entry({"web","scpanel",name},call(name)).leaf=true
 end
end
local function app()
 local p = os.getenv('SC_PANEL') or '/data/ShellCrash/panel'
 return dofile(p .. '/lua/api.lua')
end
function page() luci.template.render("web/scpanel") end
function panel() app().panel() end
function asset() app().asset() end
function read() app().read() end
function control() app().control() end
