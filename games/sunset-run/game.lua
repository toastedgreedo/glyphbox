-- SUNSET RUN
-- Arcade-style pseudo-3D racer. A gas, DOWN brake, LEFT/RIGHT steer.
-- Reach each checkpoint before the clock runs out. Every stage ends in a
-- fork: keep left or right to pick the next one. 5 levels, 15 stages,
-- 5 goals. Integer API args are floored because the web build's Lua 5.4
-- rejects fractions.
--
-- How it works:
-- * The road is a list of segments, SEG_LEN world units long. Each segment
--   has a curve amount, a hill height and maybe a roadside object. Every
--   frame the next DRAW_SEGS segments are projected to the screen (scale =
--   DEPTH / distance) and drawn from near to far as horizontal lines; a
--   segment only draws above what is already there, so hills hide the road.
-- * The stages form a triangle: level 0 has stage 0, level 1 stages 1-2,
--   level 2 stages 3-5 and so on. At the end of a stage the road splits;
--   the left branch leads to stage `stage+level+1`, the right one to the
--   stage after it. Level 4's stages end in a goal instead.
-- * mode: 0 title (the road scrolls by itself), 1 racing, 2 game over,
--   3 goal reached.

local flr,max,min=flr,math.max,math.min
-- Segment length, road half-width, camera height, projection depth,
-- horizon y, segments drawn, top speed, fork spread (distance between the
-- two branches once split), fork zone length in segments, and how far
-- ahead of the camera the player's car is.
local SEG_LEN,ROAD_W,CAM_H,DEPTH,HORIZON,DRAW_SEGS,TOP_SPEED,FORK_SPREAD,FORK_LEN,PLAYER_Z=20,50,60,64,58,60,12,130,70,64
local THEME_NAMES={"COAST","DESERT","CITY","FOREST","ALPS"}
-- Theme of each of the 15 stages (0-based index into THEMES).
local STAGE_THEME={0,1,3,2,4,1,3,0,2,4,4,2,3,1,0}
-- per theme: sky, grass masks for the two bands, roadside kinds, hill height, spacing,
-- then the skyline: zigzag height, zigzag width, wave height
local THEMES={{1,5,1,"p",20,6,0,5,1},{1,15,5,"c",8,7,12,23,2},{0,5,1,"b",15,3,14,4,4},
 {1,5,0,"t",35,4,5,6,6},{1,15,10,"t",55,5,24,50,6}}
-- Shapes for roadside objects and traffic, keyed by kind: p palm, c cactus,
-- b building, t tree, C car, T truck (r, n and s are spare, no theme uses
-- them). Each rectangle is 5 bytes: x,y,w,h,colour, each stored +79 so it
-- is a printable character. 2 world units per cell; x is from the centre,
-- y from the ground (negative = up).
local SHAPES={p=[[OERYOP<RXOR4RWOK1WROT1XROH3SSO[3SSOQ.TRO]],
c=[[N;RcOI@QVOIETQOSBQUOQFSQO]],
r=[[HJ]TOJGXRO]],
b=[[E!c}OH%STPR%STPH/STPR/STPH9STPR9STP]],
t=[[NJQTOHB]WOJ;YVOL5UUON1QSO]],
n=[[NJQTOHB]WOJ;YVOL5UUON1QSOHB]PPJ;YPPL5UPP]],
s=[[NHQVOH>]YOJ@QQPLBQQPJDQQPO@QQPQBQQPODQQP]],
C=[[GG_UOID[ROGLSROSLSROIHRPPRHRPPKEWPP]],
T=[[F7acOGKSSOSKSSON8PaPHIRPPSIRPP]]}
-- The player's car, left half: 17 rows of 16 pixels, mirrored for the
-- right half. # white, . black, space transparent.
local CAR={
"      .......   ",
"      .......   ",
"   .............",
"   .############",
"....############",
"..##############",
".###############",
".##.............",
".##.######......",
".##.............",
".############.##",
".############...",
"................",
"..#..#..        ",
"........        ",
"..#..#..        ",
"........        "}
-- Splash Wave: lead per 16th (- holds), bass root per half bar
-- One character per step; its byte value is the note. In MELODY a space
-- is a rest and - holds the note before it.
local MELODY="C-H-----G---E-G-G-A------------- -M-----L---J-L- -G------------- ----------HJ---H---G----------BC-@------------- -A-------------A------CE---H-G-G-E---C-@-------@------BC---G-E- -F-------------"
local BASS="++&&&&-----((()))($$$$''"

local stage,level,stageLen,theme,curve,sideKind,sideX,seed
-- stage 0-14 and its level 0-4, length in segments, THEMES entry; per
-- segment: curve, roadside object kind and x (nil = none); stage random seed.
local mode,frames,pos,playerX,speed,timeLeft,score,hiScore,crash,ghostSide,bgScroll,passedCheckpoint,msgTimer,lastStep,fxTimer=0,0,0,0,0,0,0,0,0,0,0,0,0,-1,0
-- pos: camera distance along the stage. playerX: car x in road widths.
-- crash: frames left of a crash spin. ghostSide: which side the branch not
-- taken trails off to after a fork (0 = none). bgScroll: skyline offset.
-- lastStep: last music step played. fxTimer: frames the melody stays
-- quiet while a sound effect uses its channel.
local msg,offRoad=""
-- traffic: up to 8 cars {z, v speed, x, k shape}. Per drawn segment n:
-- segX world x of the road centre (curves add up), scrX/scrY/scrScale its
-- projection, clipY the lowest screen row still free, roadA/roadB the main
-- and second road centre. bigCache: bigText pixel lists per string.
local traffic,segX,scrX,scrY,scrScale,clipY,roadA,roadB,bigCache={},{},{},{},{},{},{},{},{}

-- Name of a stage's theme.
local function stageName(s) return THEME_NAMES[STAGE_THEME[s+1]+1] end
-- Seeded random 0..n-1, so each stage's road is the same every time.
local function random(n) seed=seed*16807%2147483647 return seed%n end
-- Sound effect on channel 1 (note, wave, frames); mutes the melody meanwhile.
local function playFx(note,wave,dur) sfx(1,note,6,wave,dur) fxTimer=dur end

-- Build stage `s`: its level, length, curves and roadside objects.
local function buildStage(s)
  stage,level=s,0
  while (level+1)*(level+2)/2<=s do level=level+1 end
  theme=THEMES[STAGE_THEME[s+1]+1]
  stageLen,curve,sideKind,sideX,seed=640+level*40,{},{},{},s*977+13
  -- Curves come in runs of 20-69 segments, a third of them straight; each
  -- bend eases in and out along half a sine wave.
  local i,last=DRAW_SEGS,stageLen-FORK_LEN-40
  while last-i>10 do
    local runLen=min(20+random(50),last-i)
    local bend=random(3)<1 and 0 or (random(2)*2-1)*(.3+random(7)/10)*(.6+level*.12)
    for j=0,runLen-1 do curve[i+j]=bend*sin(j/runLen/2) end
    i=i+runLen
  end
  -- A roadside object every theme[6] segments, on a random side.
  for j=s>0 and DRAW_SEGS+2 or 8,stageLen-1 do
    local kinds=theme[4]
    if j%theme[6]==0 then
      local pick=random(#kinds)+1
      sideKind[j],sideX[j]=kinds:sub(pick,pick),(random(2)*2-1)*(65+random(9)*5)
    end
  end
end

-- Hill height at segment i: flat at the start and in the fork zone.
local function hillY(i)
  return theme[5]*clamp(min(i-DRAW_SEGS,stageLen-FORK_LEN-40-i)/40,0,1)*(sin(i/83)+.5*sin(i/37))
end

-- road centres for segment i: main, second (fork or fading old branch)
local function roadCentres(i)
  if level<4 and i>=stageLen-FORK_LEN then
    -- Fork: the two branches ease apart (smoothstep) over 42 segments.
    local e=min(1,(i-stageLen+FORK_LEN)/42)
    e=FORK_SPREAD*e*e*(3-2*e)
    return -e,e
  end
  -- Just after a fork, the branch not taken curves away.
  if ghostSide~=0 and i<40 then return 0,ghostSide*(2*FORK_SPREAD+i*i) end
  return 0,false
end

-- rectf with fractional coordinates, clipped to the screen and to
-- `clipBottom`; never less than 1 px wide or high.
local function box(x,y,w,h,colour,clipBottom)
  local left,right,top,bottom=flr(x),flr(x+w),flr(y),flr(y+h)
  left,top=max(left,0),max(top,0)
  right,bottom=min(max(right,left+1),128),min(max(bottom,top+1),clipBottom or 128)
  if right>left and bottom>top then rectf(left,top,right-left,bottom-top,colour) end
end

-- Draw a shape from SHAPES at screen (atX,atY) and `scale`, mirrored if
-- `mirror`. Black parts get a white outline when big enough to see, drawn
-- first so the fills cover it.
local function drawShape(shape,atX,atY,scale,mirror,clipBottom)
  if scale>.12 then
    for pass=0,1 do
      for j=1,#shape,5 do
        local x,y,width,height,colour=shape:byte(j,j+4)
        x,y,width,height,colour=x-79,y-79,width-79,height-79,colour-79
        if mirror then x=-x-width end
        if pass>0 then box(atX+x*scale,atY+y*scale,width*scale,height*scale,colour,clipBottom)
        elseif colour<1 and scale>.4 then box(atX+x*scale-1,atY+y*scale-1,width*scale+2,height*scale+2,1,clipBottom) end
      end
    end
  end
end

-- One screen row of road at centre x, half-width halfW: the kerb (white
-- on alternate bands), black tarmac, and lane lines on the white bands.
local function roadLine(x,halfW,y,band)
  box(x-halfW*1.15,y,halfW*2.3,1,band)
  box(x-halfW,y,halfW*2,1,0)
  if band>0 then box(x-halfW*.37,y,halfW/15,1,1) box(x+halfW*.3,y,halfW/15,1,1) end
end

-- A banner across the road at drawn segment n, `offset` from its centre.
local function drawArch(n,offset)
  local scale=scrScale[n]
  box(scrX[n]+offset*scale-ROAD_W*1.4*scale,scrY[n]-ROAD_W*1.7*scale,ROAD_W*2.8*scale,8*scale,1,clipY[n])
end

-- Big outlined text, each font pixel drawn `size` px square. The text is
-- printed once into the top corner of the screen and read back with pget
-- to learn its pixels; the list is cached.
local function bigText(text,x,y,size)
  local pixels,width=bigCache[text],#text*6
  if not pixels then
    pixels={}
    rectf(0,0,128,8,0) print(text,0,0,1)
    for j=0,width*7 do
      if pget(j%width,flr(j/width))>0 then pixels[#pixels+1]=j end
    end
    bigCache[text]=pixels
  end
  for pass=0,1 do for _,j in ipairs(pixels) do
    rectf(x+j%width*size-1+pass,y+flr(j/width)*size-1+pass,size+2-pass*2,size+2-pass*2,pass)
  end end
end

-- Draw sky, sun, skyline, road, roadside objects, banners and traffic.
local function drawScene()
  local themeIndex,sky=STAGE_THEME[stage+1],theme[1]
  rectf(0,0,128,HORIZON,sky) rectf(0,HORIZON,128,70,0)
  local scroll=flr(bgScroll)
  if themeIndex==0 then
    -- The coast's striped setting sun.
    local x=(100-flr(scroll/4))%200-36
    circf(x,HORIZON-13,13,0)
    for k=0,3 do rectf(x-14,HORIZON-9+k*3,29,k+1,1) end
  end
  -- Skyline: a zigzag plus a slow wave, scrolled sideways on bends.
  for x=0,127 do
    local h=flr(theme[7]*abs((x+scroll)/theme[8]%2-1)+theme[9]*sin((x+scroll)/97))
    if h>0 then rectf(x,HORIZON-h,1,h,1-sky) end
  end
  -- Camera: height follows the hill under the player; road x adds up the
  -- curves of the segments ahead.
  local base=flr(pos/SEG_LEN)
  local at=(pos+PLAYER_Z)/SEG_LEN
  local whole=flr(at)
  local camY=hillY(whole)+(hillY(whole+1)-hillY(whole))*(at-whole)+CAM_H
  local x,dx=0,-(curve[base] or 0)*1.5*(pos/SEG_LEN-base)
  for n=0,DRAW_SEGS+1 do segX[n]=x x=x+dx dx=dx+(curve[base+n] or 0)*1.5 end
  at=at-base
  whole=flr(at)
  local camX=segX[whole]+(segX[whole+1]-segX[whole])*(at-whole)+playerX*ROAD_W
  for n=1,DRAW_SEGS+1 do
    local i=base+n
    local scale=DEPTH/(i*SEG_LEN-pos)
    scrX[n],scrY[n],scrScale[n]=64+(segX[n]-camX)*scale,HORIZON+(camY-hillY(i))*scale,scale
    roadA[n],roadB[n]=roadCentres(i)
  end
  -- Road and grass, near to far, one row at a time; bands of 3 segments
  -- alternate the grass pattern and kerb colour.
  local topY=128
  for n=1,DRAW_SEGS do
    local nearY,farY,nearB=scrY[n],scrY[n+1],roadB[n]
    clipY[n]=topY
    if farY<topY and farY<nearY then
      local band,farB=flr((base+n)/3)%2,roadB[n+1] or nearB
      for y=max(-flr(-farY),0),min(-flr(-min(nearY,topY))-1,127) do
        local t=(y-farY)/(nearY-farY)
        local centreX,scale=scrX[n+1]+(scrX[n]-scrX[n+1])*t,scrScale[n+1]+(scrScale[n]-scrScale[n+1])*t
        rectf(0,y,128,1,flr(theme[2+band]/2^(y%4))%2)
        roadLine(centreX+(roadA[n+1]+(roadA[n]-roadA[n+1])*t)*scale,ROAD_W*scale,y,band)
        if nearB then roadLine(centreX+(farB+(nearB-farB)*t)*scale,ROAD_W*scale,y,band) end
        topY=min(topY,y)
      end
    end
  end
  -- Objects, far to near so nearer ones cover farther ones.
  for n=DRAW_SEGS,1,-1 do
    local i,scale,mainX=base+n,scrScale[n],roadA[n]
    local objX=sideX[i]
    if objX then drawShape(SHAPES[sideKind[i]],scrX[n]+(objX+(objX>0 and -mainX or mainX))*scale,scrY[n],scale*2,objX>0,clipY[n]) end
    -- Banners: one over each branch just past the fork, the checkpoint
    -- (the start line on stage 0), and the goal.
    if level<4 and i==stageLen+10 then drawArch(n,mainX) drawArch(n,roadB[n]) end
    if i==(stage>0 and 10 or 6) then drawArch(n,0) end
    if level>3 and i==stageLen then drawArch(n,0) end
    for _,car in ipairs(traffic) do
      local frac=car.z/SEG_LEN-i
      if frac>=0 and frac<1 then
        local carScale=scale+(scrScale[n+1]-scale)*frac
        drawShape(SHAPES[car.k],scrX[n]+(scrX[n+1]-scrX[n])*frac+(car.x+(car.x<0 and mainX or roadB[n] or mainX))*carScale,scrY[n]+(scrY[n+1]-scrY[n])*frac,carScale*2,false,clipY[n])
      end
    end
  end
end

-- New race from stage 0 with 62 seconds on the clock.
local function startRace()
  mode,score,timeLeft,crash,speed,playerX,pos,ghostSide,passedCheckpoint,bgScroll,msg,msgTimer=1,0,62,0,0,0,0,0,1,0,"GO!",30
  playFx(72,0,15)
  buildStage(0)
  for _,car in ipairs(traffic) do car.z=-1e6 end
end

-- Load the high score and park the traffic out of sight.
function _init()
  hiScore=tonumber(load(0)) or 0
  for j=1,8 do traffic[j]={z=-1e6,v=0} end
  buildStage(0)
end

-- Drive, steer, crash, run the clock and traffic, change stage at a fork,
-- and step the music.
function _update()
  frames=frames+1
  msgTimer,fxTimer=msgTimer-1,fxTimer-1
  if mode<1 then
    -- Title: the road drives itself.
    pos,playerX=(pos+8)%((stageLen-FORK_LEN-60)*SEG_LEN),0
    bgScroll=bgScroll+(curve[flr(pos/SEG_LEN)+3] or 0)
    if btnp(4) and frames>15 then startRace() end
  else
    local seg=flr((pos+PLAYER_Z)/SEG_LEN)
    local bend,objX=curve[seg] or 0,sideX[seg]
    local mainX,forkX=roadCentres(seg)
    local worldX=playerX*ROAD_W
    -- Distance to the nearer road; more than half a road plus 6 is off-road.
    local dist,nearestX=abs(worldX-mainX),mainX
    if forkX and abs(worldX-forkX)<dist then dist,nearestX=abs(worldX-forkX),forkX end
    offRoad=dist>ROAD_W+6
    if mode<2 and crash<1 then
      -- Gas eases off near top speed; grass slows you down.
      speed=speed+(btn(4) and .11*(1-speed/TOP_SPEED)+.02 or btn(1) and -.3 or -.04)-(offRoad and speed>5 and .25 or 0)
      playerX=playerX+((btn(3) and 1 or 0)-(btn(2) and 1 or 0))*min(1,speed/4)*.05
      timeLeft=timeLeft-1/30
      if timeLeft<10 and frames%30<1 then playFx(84,0,4) end
      if timeLeft<=0 then timeLeft,mode,msg=0,2,"GAME OVER" playFx(36,1,30) end
      score=score+flr(offRoad and speed or speed*3)
      -- Hit a roadside object.
      if objX and speed>2 and abs(objX+(objX>0 and -mainX or mainX)-worldX)<26 then crash=45 playFx(24,2,25) end
    else
      speed=speed-(crash>0 and .4 or .1)
    end
    -- After a crash the car is put back on the nearest road.
    if crash>0 then crash=crash-1 if crash<1 then playerX=nearestX/ROAD_W end end
    speed=clamp(speed,0,TOP_SPEED)
    -- Bends push the car outwards, more at speed.
    playerX=clamp(playerX-bend*(speed/TOP_SPEED)^2*.045,-5,5)
    pos=pos+speed
    bgScroll=bgScroll+bend*speed*.12
    for j,car in ipairs(traffic) do
      car.z=car.z+car.v
      if car.z<pos-40 or car.z>pos+1800 then
        -- Out of range: respawn ahead (cars past the first 2+level stay
        -- parked, and none spawn in the fork zone).
        local spawnZ=pos+1200-rnd(100)
        car.z,car.x,car.v,car.k=-1e6,(rnd(3)-1)*33,4+rnd(5),rnd(4)<1 and "T" or "C"
        if j<=2+level and mode<2 and spawnZ<(stageLen-FORK_LEN-20)*SEG_LEN then car.z=spawnZ end
      end
      -- Bump into a car: slow down and get pushed aside.
      if mode<2 and crash<1 and abs(car.z-pos-PLAYER_Z)<14 and abs(car.x+(car.x<0 and mainX or forkX or mainX)-worldX)<24 then
        speed,playerX,car.z=min(speed,car.v*.5),playerX+(worldX>car.x and .3 or -.3),car.z+30
        playFx(40,2,8)
      end
    end
    if mode>1 then
    elseif passedCheckpoint<1 and seg>=10 then
      passedCheckpoint,timeLeft,msgTimer,msg=1,timeLeft+52-level*2,60,"CHECKPOINT"
      playFx(76,0,20)
    elseif level<4 and seg>stageLen-110 and msgTimer<1 then
      -- Approaching the fork: show where each branch goes.
      msg,msgTimer="<"..stageName(stage+level+1).."  "..stageName(stage+level+2)..">",9
    end
    if mode<2 and seg>=stageLen then
      if level<4 then
        -- Through the fork: start the chosen stage, keeping the car where it
        -- is on screen; the other branch trails off on `ghostSide`.
        local side=worldX<0 and -1 or 1
        playerX,pos,ghostSide,passedCheckpoint,msgTimer=playerX-side*FORK_SPREAD/ROAD_W,pos-stageLen*SEG_LEN,-side,0,60
        buildStage(stage+level+1+(side+1)/2)
        msg=stageName(stage)
        for _,car in ipairs(traffic) do car.z=-1e6 end
      else
        mode,msg,score=3,"GOAL "..stageName(stage),score+flr(timeLeft)*2000
        playFx(84,0,30)
      end
      if score>hiScore then hiScore=score save(0,""..hiScore) end
    end
    if mode>1 and speed<.1 and btnp(4) then mode,pos,msgTimer=0,0,0 buildStage(0) end
  end
  -- Music: about 10.5 steps a second (one per 2.86 frames). Bass on every
  -- other step, an octave up on every fourth; the melody note lasts as long
  -- as the holds after it.
  local step=flr(frames*.35)
  if step~=lastStep and mode<2 then
    lastStep=step
    local s,len=step%192+1,1
    local note=MELODY:byte(s)
    if s%2>0 then sfx(0,BASS:byte(flr(s/8-.1)+1)+(s%4>2 and 12 or 0),4,1,4) end
    if fxTimer<1 and note>45 then
      while MELODY:byte(s+len)==45 do len=len+1 end
      sfx(1,note,3,1,flr(len*2.86)-1)
    end
  end
end

-- Draw the scene, the player's car and the HUD.
function _draw()
  drawScene()
  if mode>0 then
    -- Car leans 1 px while steering (the roof 2 px), wobbles while crashing.
    local lean=crash>0 and flr(crash/3)%3-1 or mode<2 and (btn(2) and -1 or btn(3) and 1 or 0) or 0
    local carY=109+(crash>0 and rnd(2) or 0)
    for row=1,17 do
      local pixels=CAR[row]
      for x=1,32 do
        local pixel=pixels:byte(x<17 and x or 33-x)
        if pixel>32 then pset(47+x+lean*(row<7 and 2 or row<12 and 1 or 0),carY+row,pixel>40 and 1 or 0) end
      end
    end
  end
  rectf(0,0,128,9,0)
  print(score,1,1,1)
  if mode<1 then
    bigText("SUNSET",29,18,2) bigText("RUN",47,36,2)
    hint(40,80) print("START",59,80,1)
    print("HI "..hiScore,55-#(""..hiScore)*3,90,1)
  else
    print(flr(speed*24).."KM",98,1,1)
    local secs=flr(min(timeLeft,99))
    bigText(""..flr(secs/10),52,2,2) bigText(""..secs%10,64,2,2)
    if msgTimer>0 or mode>1 then
      rectf(62-#msg*3,31,#msg*6+3,9,0) print(msg,64-#msg*3,32,1)
    end
  end
end
