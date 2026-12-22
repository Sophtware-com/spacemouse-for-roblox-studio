local V={} ; local Vector3={}
local function v(x,y,z) return setmetatable({X=x,Y=y,Z=z},V) end
Vector3.new=function(x,y,z) return v(x or 0,y or 0,z or 0) end
Vector3.xAxis=v(1,0,0);Vector3.yAxis=v(0,1,0);Vector3.zAxis=v(0,0,1)
local function dot(a,b) return a.X*b.X+a.Y*b.Y+a.Z*b.Z end
local function cross(a,b) return v(a.Y*b.Z-a.Z*b.Y,a.Z*b.X-a.X*b.Z,a.X*b.Y-a.Y*b.X) end
V.__index=function(s,k)
 if k=="Magnitude" then return math.sqrt(dot(s,s)) elseif k=="Unit" then local m=s.Magnitude return v(s.X/m,s.Y/m,s.Z/m)
 elseif k=="Min" then return function(a,b) return v(math.min(a.X,b.X),math.min(a.Y,b.Y),math.min(a.Z,b.Z)) end
 elseif k=="Max" then return function(a,b) return v(math.max(a.X,b.X),math.max(a.Y,b.Y),math.max(a.Z,b.Z)) end end
 error("Vector3 has no "..tostring(k)) end
V.__add=function(a,b) return v(a.X+b.X,a.Y+b.Y,a.Z+b.Z) end
V.__sub=function(a,b) return v(a.X-b.X,a.Y-b.Y,a.Z-b.Z) end
V.__unm=function(a) return v(-a.X,-a.Y,-a.Z) end
V.__mul=function(a,b) if type(a)=="number" then a,b=b,a end return v(a.X*b,a.Y*b,a.Z*b) end
V.__div=function(a,b) return v(a.X/b,a.Y/b,a.Z/b) end
local C={} ; local CFrame={}
local function cf(p,x,y,z) return setmetatable({Position=p,x_=x,y_=y,z_=z},C) end -- columns
local X,Y,Z=Vector3.xAxis,Vector3.yAxis,Vector3.zAxis
CFrame.new=function(a,b,c) if a==nil then a=v(0,0,0) elseif type(a)=="number" then a=v(a,b,c) end return cf(a,X,Y,Z) end
local function rot(c,d) return c.x_*d.X+c.y_*d.Y+c.z_*d.Z end
C.__index=function(s,k)
 if k=="LookVector" then return -s.z_ elseif k=="RightVector" then return s.x_ elseif k=="UpVector" then return s.y_
 elseif k=="Rotation" then return cf(v(0,0,0),s.x_,s.y_,s.z_)
 elseif k=="VectorToWorldSpace" then return rot
 elseif k=="Orthonormalize" then return function(c) local z=c.z_.Unit local x=cross(c.y_,z).Unit return cf(c.Position,x,cross(z,x),z) end
 elseif k=="Lerp" then return function(a,b,t) return cf(a.Position+(b.Position-a.Position)*t,b.x_,b.y_,b.z_) end end
 error("CFrame has no "..tostring(k)) end
C.__mul=function(a,b) if getmetatable(b)==V then return rot(a,b)+a.Position end
 return cf(rot(a,b.Position)+a.Position,rot(a,b.x_),rot(a,b.y_),rot(a,b.z_)) end
C.__add=function(a,b) return cf(a.Position+b,a.x_,a.y_,a.z_) end
C.__sub=function(a,b) return cf(a.Position-b,a.x_,a.y_,a.z_) end
CFrame.lookAt=function(p,t,up) local z=(p-t).Unit local x=cross(up or Y,z).Unit return cf(p,x,cross(z,x),z) end
CFrame.fromAxisAngle=function(k,a) k=k.Unit local function r(q) return q*math.cos(a)+cross(k,q)*math.sin(a)+k*(dot(k,q)*(1-math.cos(a))) end return cf(v(0,0,0),r(X),r(Y),r(Z)) end

local function signal() local s={list={}} function s:Connect(f) table.insert(s.list,f) return {Disconnect=function() end} end
 function s:Fire(...) for _,f in s.list do f(...) end end return s end
local any; any=setmetatable({},{__index=function() return any end,__call=function() return any end})
local UDim2={new=function() return any end,fromScale=function() return any end,fromOffset=function() return any end}
local Vector2={new=function() return any end}
local Color3={new=function() return any end,fromRGB=function() return any end}
local UDim={new=function() return any end}
local Enum={}; setmetatable(Enum,{__index=function(t,k) local e=setmetatable({},{__index=function(u,n) local i={k.."."..n} rawset(u,n,i) return i end}) rawset(t,k,e) return e end})
local DockWidgetPluginGuiInfo={new=function() return any end}
local created={}
local Instance={new=function(c) local o={ClassName=c,Activated=signal(),Destroy=function() end} table.insert(created,o) return o end}
local clock=0
local os={clock=function() return clock end}
local spawned
local task={spawn=function(f) spawned=coroutine.create(f) assert(coroutine.resume(spawned)) end,wait=function() coroutine.yield() end,delay=function() end}
local camera={FieldOfView=70}
local hit=nil
local workspace={CurrentCamera=camera,Raycast=function() return hit end}
local sel={}
local Selection={Get=function() return sel end,SelectionChanged=signal()}
local RunService={IsRunning=function() return false end,RenderStepped=signal()}
local sock
local HttpService={CreateWebStreamClient=function() sock={MessageReceived=signal(),Error=signal(),Closed=signal(),ConnectionState=Enum.WebStreamClientState.Open,Close=function() end} return sock end}
local game={GetService=function(_,n) return ({HttpService=HttpService,RunService=RunService,CoreGui={},Selection=Selection})[n] end}
local studio={Theme={GetColor=function(_,x) assert(x) return x end},ThemeChanged=signal()}
local settings=function() return {Studio=studio} end
local saved={speed=2}
local function tb() return {Click=signal(),SetActive=function() end} end
local power=tb()
local first=true
local plugin={GetSetting=function(_,k) return saved[k] end,SetSetting=function(_,k,x) saved[k]=x end,Unloading=signal(),
 CreateToolbar=function() return {CreateButton=function() if first then first=false return power end return tb() end} end,
 CreateDockWidgetPluginGui=function() return {Enabled=false,GetPropertyChangedSignal=function() return signal() end} end}
do
--PLUGIN--
_G.t={modeOptions,setModeOption}
end
local modeOptions,setModeOption=_G.t[1],_G.t[2]
local function reset() camera.CFrame=CFrame.lookAt(v(0,10,50),v(0,10,0)) hit={Position=v(0,10,0)} sel={} end
local function frames(n) for _=1,n do clock+=1/60 RunService.RenderStepped:Fire(1/60) end end
local function send(m) sock.MessageReceived:Fire(m) end
local function push(m,n) send("m "..m) frames(n or 30) send("m 0 0 0 0 0 0") frames(60) end
local function near(a,b,e) return (a-b).Magnitude<(e or .01) end
local function check(n,ok) print((ok and "ok   " or "FAIL ")..n) end
local function P() return camera.CFrame.Position end
send("d 1")
do
 local function all(t,want) for k,x in t do if string.sub(k,1,6)=="invert" and x~=want then return false end end return true end
 check("defaults: orbit unreversed, fly reversed",all(modeOptions.orbit,false) and all(modeOptions.fly,true))
 local real,n={CFrame=CFrame.new(0,10,0),Size=v(4,4,4),IsA=function(_,c) return c=="BasePart" end},0
 local pushes={"350 0 0 0 0 0","0 350 0 0 0 0","0 0 350 0 0 0"}
 for _,m in pushes do
  reset() Selection.SelectionChanged:Fire() frames(1) push(m) local d1=(P()-v(0,10,50)).Unit
  reset() sel={real} Selection.SelectionChanged:Fire() frames(1) push(m) local d2=(P()-v(0,10,50)).Unit
  if (d1-d2).Magnitude<.2 then n+=1 end
 end
 check("defaults: Auto, and a push goes the same way in fly and orbit",n==3 and saved.mode==nil)
 reset() Selection.SelectionChanged:Fire() frames(1)
 send("b 103 1") check("V1 goes from Auto to Orbit",saved.mode=="orbit")
 for k in modeOptions.fly do if string.sub(k,1,6)=="invert" then modeOptions.fly[k]=false end end -- raw directions below
end
reset() push("350 0 0 0 0 0") check("orbit: push right, scene goes right (camera left)",P().X<-1 and near(v(0,P().Y,P().Z),v(0,10,50),1))
reset() push("0 -350 0 0 0 0") check("orbit: push away, scene recedes",P().Z>51)
reset() push("0 0 -350 0 0 0") check("orbit: lift, scene rises (camera drops)",P().Y<9)
reset() push("0 0 0 0 0 350") check("orbit: twist keeps distance and aims at pivot",math.abs((P()-v(0,10,0)).Magnitude-50)<.01 and near(camera.CFrame.LookVector,(v(0,10,0)-P()).Unit) and math.abs(P().X)>1)
local a=P() check("orbit: clockwise twist turns scene clockwise from above (camera ccw, to +X)",a.X>0)
reset() push("0 0 0 350 0 0",400) check("orbit: tilt stops before flipping",math.abs(camera.CFrame.LookVector.Y)<=math.sin(math.rad(89.01)) and camera.CFrame.UpVector.Y>0 and math.abs(camera.CFrame.RightVector.Y)<1e-6)
reset() push("10 10 10 10 10 10") check("deadzone holds still",near(P(),v(0,10,50),1e-9))
reset() send("b 103 1") send("b 103 0") check("V1 switches to fly",saved.mode=="fly")
push("0 -350 0 0 0 0") check("fly: push forward goes forward",P().Z<49)
reset() push("350 0 0 0 0 0") check("fly: right goes right",P().X>1)
reset() push("0 0 0 0 0 350") check("fly: clockwise twist turns right, in place",camera.CFrame.LookVector.X>.1 and near(P(),v(0,10,50),1e-6))
reset() push("0 0 0 0 350 0") check("fly: level horizon ignores roll",math.abs(camera.CFrame.RightVector.Y)<1e-6)
send("b 105 1") reset() push("0 0 0 0 350 0") check("fly: roll works with horizon off",math.abs(camera.CFrame.RightVector.Y)>.1) send("b 105 1")
send("b 27 1") reset() push("0 0 0 0 0 350") check("lock rotation",near(camera.CFrame.LookVector,v(0,0,-1))) send("b 27 1")
send("b 104 1") reset() push("350 100 0 0 0 90") check("one axis at a time",math.abs(P().Z-50)<1e-6 and P().X>1) send("b 104 1")
reset() send("b 3 1") frames(5) send("b 3 0") frames(30) check("tap Top looks down",near(camera.CFrame.LookVector,v(0,-1,0)))
push("350 0 0 0 0 0") check("pan from top view stays top",near(camera.CFrame.LookVector,v(0,-1,0)))
push("0 0 0 0 0 350") check("twist from top has no NaN",P().X==P().X)
reset() send("b 3 1") frames(40) send("b 3 0") frames(30) check("hold Top looks up",near(camera.CFrame.LookVector,v(0,1,0)))
reset() sel={{CFrame=CFrame.new(100,0,0),Size=v(4,4,4),IsA=function(_,c) return c=="BasePart" end}}
send("b 2 1") frames(30) check("Fit frames the selection",near(camera.CFrame.LookVector,(v(100,0,0)-P()).Unit) and (P()-v(100,0,0)).Magnitude<10)
send("b 999 1") check("unknown button ignored",true)
reset() send("m 350 0 0 0 0 0") frames(5) sock.Closed:Fire() frames(60) local q=P() frames(30) check("lost connection stops the camera",near(P(),q,1e-9))
coroutine.resume(spawned) check("reconnects",sock~=nil and #sock.Closed.list==1)
power.Click:Fire() send("m 350 0 0 0 0 0") q=P() frames(10) check("off ignores the puck",near(P(),q,1e-9))
power.Click:Fire()
local function text(t) for _,o in created do if o.Text==t then return true end end return false end
check("turning on says so",text("SpaceMouse on"))
check("both modes start from the old shared speed",modeOptions.orbit.speed==2 and modeOptions.fly.speed==2)
coroutine.resume(spawned) send("d 1")
while saved.mode~="orbit" do send("b 103 1") end
setModeOption("invertX",true) setModeOption("speed",1)
check("changes are saved for one mode only",saved["orbit_invertX"]==true and saved["fly_invertX"]==nil and modeOptions.fly.invertX==false and modeOptions.fly.speed==2)
check("panel names the mode",text("Orbit settings"))
reset() push("350 0 0 0 0 0") check("orbit reverse applies in orbit",P().X>1)
send("b 103 1") check("V1 switches the panel and shows a note",text("Fly settings") and text("Fly mode"))
reset() push("350 0 0 0 0 0") check("orbit reverse does not touch fly",P().X>1)
setModeOption("invertX",true) reset() push("350 0 0 0 0 0") check("fly reverse applies in fly",P().X<-1)
-- Auto: currently fly, with fly's left/right reversed and orbit's reversed too
setModeOption("invertX",false)
local part={CFrame=CFrame.new(0,10,0),Size=v(4,4,4),IsA=function(_,c) return c=="BasePart" end}
local folder={IsA=function(_,c) return c=="Folder" end,GetChildren=function() return {} end}
local function pick(list) sel=list Selection.SelectionChanged:Fire() frames(1) end
reset() pick({}) send("b 103 1") check("V1 reaches Auto after Fly",saved.mode=="auto" and text("Auto mode") and text("Fly settings (Auto picked this)"))
push("0 0 0 0 0 350") check("auto: nothing selected turns in place",near(P(),v(0,10,50),1e-6))
reset() pick({part}) check("auto: panel follows the selection",text("Orbit settings (Auto picked this)"))
push("0 0 0 0 0 350") check("auto: selection orbits it",P().X>1 and math.abs((P()-v(0,10,0)).Magnitude-50)<.01)
reset() pick({folder}) push("0 0 0 0 0 350") check("auto: selecting something with no shape flies",near(P(),v(0,10,50),1e-6))
reset() send("m 0 0 0 0 0 350") frames(10) sel={part} Selection.SelectionChanged:Fire() frames(20) check("auto: selecting mid-push keeps flying",near(P(),v(0,10,50),1e-6))
send("m 0 0 0 0 0 0") frames(60) check("auto: switches once the puck rests",text("Orbit settings (Auto picked this)"))
send("b 103 1") check("V1 goes back to Orbit",saved.mode=="orbit" and text("Orbit settings"))
reset() pick({}) send("m 0 -350 0 0 0 0") frames(20) send("b 103 1") q=P() frames(10) check("switching mode mid-push leaves no kick",near(P(),q,1e-9))
while saved.mode~="auto" do send("b 103 1") end
local model={IsA=function(_,c) return c=="Model" end,FindFirstChildWhichIsA=function() return part end}
folder.GetChildren=function() return {model} end
pick({folder}) check("auto: folder holding a model counts as a selection",text("Orbit settings (Auto picked this)"))
for _,o in created do if o.ClassName=="TextButton" then o.Activated:Fire() end end check("every panel button runs",true)
