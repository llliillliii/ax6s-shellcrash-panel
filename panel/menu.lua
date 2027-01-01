local p=os.getenv('SC_HEADER') or '/usr/lib/lua/luci/view/web/inc/header.htm'
local f=assert(io.open(p));local s=f:read('*a');f:close()
local target='build_url("web","scpanel")'
if s:find(target,1,true)then return end
-- Replace a legacy panel link instead of showing two identical "ShellCrash" entries.
s=s:gsub('build_url%("web","shellcrash"%)','build_url("web","scpanel")')
if s:find(target,1,true)then
 local o=assert(io.open(p..'.new','w'));assert(o:write(s));o:close();assert(os.rename(p..'.new',p))
 return
end
local link='<li><a href="<%=luci.dispatcher.build_url("web","scpanel")%>">ShellCrash</a></li>\n'
local count=0
s=s:gsub('(<ul>)(.-)(</ul>)',function(a,b,c)count=count+1;return a..b..link..c end)
assert(count>0,'Unsupported Xiaomi menu structure; header preserved')
local o=assert(io.open(p..'.new','w'));assert(o:write(s));o:close();assert(os.rename(p..'.new',p))
