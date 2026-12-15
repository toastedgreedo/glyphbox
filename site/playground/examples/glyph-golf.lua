-- GLYPH GOLF: four holes of top-down golf, with a first-person view of each
-- swing and a zoomed-in putting green. Extra courses can be scanned in from
-- expansion cards and are kept in save slots 1-3.
--
-- Everything runs off `state`:
--   6  title screen: pick BASE or EXP course, UP opens the expansion manager
--   0  aim on the course map (left/right aim, up/down change club)
--   1  power meter       2  accuracy meter (both in the first-person view)
--   5  swing animation   3  ball flying / rolling over the course
--   4  ball stopped: shows HOLE!, a penalty, or STOPPED; A carries on
--   8  aim on the green  9  putt power      10  putt rolling
--   11 expansion manager 12 scanning an expansion card
--   7  round summary
-- Ball positions are in pixels on the 128x128 course; each map tile is 8 px.

local holeStrokes,totalStrokes,totalPar,hole=0,0,0,1
local ballX,ballY=0,0          -- ball position on the course (or on the green when putting)
local velX,velY=0,0            -- ball velocity across the ground
local height,velZ=0,0          -- ball height above the ground, and its vertical speed
local club=1                   -- 1 driver, 2 iron, 3 wedge, 4 putter
local swingTimer=0             -- frames left in the swing animation
local inHole=false
local state=6
local aim=0                    -- aim angle, radians
local power=0                  -- power meter 0..100
local powerStep=3.5            -- power meter speed (changes sign at each end)
local accuracy,accuracyStep=0,0 -- accuracy meter -30..30 and its speed
local windX,windY,windName=0,0,"--"
local greenSlope=0             -- sideways pull on a putt
local lastX,lastY=0,0          -- where the ball was hit from (penalties return it here)
local penalty=nil              -- penalty text, or nil
local holeX,holeY=0,0          -- the cup, in course pixels

-- Clubs, five values each: name, power, loft, wind effect, roll friction.
local CLUBS={"DRV",.029,2.6,1,.97,"IRN",.016,3.3,1.5,.91,"WDG",.01,3.9,2,.85,"PTR",.015,0,0,.97}
-- Map characters in tile order: tile 0 G green, 1 . fairway, 2 : rough,
-- 3 S sand, 4 W water, 5 T trees, 6 H the cup, 7 space = the tee.
local TILE_CHARS="G.:SWTH "
-- Ground friction per tile (index = tile + 1).
local TILE_FRICTION={.98,.95,.85,.6,1,1,1,.95}
-- The four built-in holes, separated by commas. Each is a 16x16 map,
-- row by row, run-length encoded: a count then a map character from
-- TILE_CHARS ("20T8.6T" = 20 trees, 8 fairway, 6 trees ...).
local BASE_COURSE="20T8.6T12.4T3.3G2.8T3.1G1H1G2.8T3.3G2.8T8.8T8.8T3.1S4.8T8.8T8.8T3.1S4.8T8.8T8.8T3.1 4.36T,20T6.2G8T6.1G1H8T6.2G8T3.1S4.8T8.8T8W8T8W8T8.8T8.8T3.1S4.8T8.8T8.8T3.1 4.36T,20T8.6T12.4T2.8W2.4T2.1W6G1W2.4T2.1W2G1H3G1W2.4T2.1W6G1W2.4T2.8W2.4T12.4T12.4T5.1S6.4T12.4T12.4T6.1 5.34T,20T3.3G2.8T3.1G1H1G2.8T3.3G2.8T8W8T8W8T3.1S4.8T3.1S4.8T8.8T8.8T8W8T8W8T8.8T3.1 4.36T"
-- Hole maps and pars: base course, expansion course, and the one being played.
-- courseType: 0 base, 1 expansion. SCORE_NAMES: strokes against par, -2..+2.
local baseHoles,expHoles,expPars,courseHoles,coursePars,BASE_PARS,courseType,SCORE_NAMES={},{},{},{},{},{3,4,3,5},0,{"-2","-1","PAR","+1","+2"}

-- Short local copies of the library and console functions: a local is
-- cheaper in the cart than looking up a global each time.
local cos,sin,atan2,abs,sub,rep,gmatch=math.cos,math.sin,math.atan2,math.abs,string.sub,string.rep,string.gmatch
local insert,tonumber,flr,mget,rectf,rect=table.insert,tonumber,flr,mget,rectf,rect
local line,circf,circ,print,spr,pset=line,circf,circ,print,spr,pset
local frame,rnd,load,save,btnp,btn,clamp=frame,rnd,load,save,btnp,btn,clamp

-- Read the expansion course from save slots 1-3. Each slot holds one hole:
-- its par as one digit, then the run-length encoded map.
local function loadExpansions()
  expHoles,expPars={},{}
  for i=1,3 do
    local data=load(i)
    if data and data~="" then insert(expPars,tonumber(sub(data,1,1))) insert(expHoles,sub(data,2)) end
  end
end

-- Unpack hole `index` into the tile map, find the tee and the cup, and roll
-- new wind and green slope. Past the last hole, show the summary.
local function loadHole(index)
  if index>#coursePars then state=7 return end
  local tiles=""
  for count,char in gmatch(courseHoles[index],"(%d+)([^%d])") do tiles=tiles..rep(char,tonumber(count)) end
  for row=0,15 do
    for col=0,15 do
      local char=sub(tiles,row*16+col+1,row*16+col+1)
      local tile=string.find(TILE_CHARS,char,1,true) or 8
      mset(col,row,tile-1)
      if tile==8 then ballX,ballY=col*8,row*8 lastX,lastY=ballX,ballY
      elseif tile==7 then holeX,holeY=col*8+4,row*8+4 end
    end
  end
  holeStrokes,inHole,state=0,false,0
  windX,windY=(rnd(5)-2)*.12,(rnd(5)-2)*.12
  greenSlope=(rnd(5)-2)*.008
  if windX==0 and windY==0 then windName="--" elseif abs(windX)>abs(windY) then windName=windX>0 and"E"or"W" else windName=windY>0 and"S"or"N" end
end

-- Penalty stroke: put the ball back where it was hit from and show `reason`.
local function takePenalty(reason) holeStrokes=holeStrokes+1; velX=0; velY=0; height=0; velZ=0; ballX=lastX; ballY=lastY; penalty=reason; state=4 end

-- Move the ball one frame on the course: flight with gravity and wind,
-- bouncing off trees, water and out-of-bounds penalties, rolling with the
-- ground's friction, and dropping into the cup if slow enough.
local function updateFlight()
  local prevX,prevY=ballX,ballY
  ballX=ballX+velX; ballY=ballY+velY
  local inAir=height>0
  local clubIndex=(club-1)*5

  if inAir then
    height=height+velZ; velZ=velZ-.22
    velX=velX+(windX*CLUBS[clubIndex+4]*.04); velY=velY+(windY*CLUBS[clubIndex+4]*.04)
  else height,velZ=0,0 end

  if ballX<0 or ballX>127 or ballY<0 or ballY>127 then takePenalty("OB") return end

  local tileX,tileY=flr(ballX/8),flr(ballY/8)
  local tile=mget(tileX,tileY)

  if inAir then
    -- Low enough to hit a tree: bounce back.
    if tile==5 and height<12 then ballX,ballY,velX,velY=prevX,prevY,-velX*.4,-velY*.4 end
  else
    if tile==4 then takePenalty("SPLASH") return
    elseif tile==5 then
      -- Rolled into trees: lost if trees on all four sides, else bounce off.
      if mget(tileX-1,tileY)==5 and mget(tileX+1,tileY)==5 and mget(tileX,tileY-1)==5 and mget(tileX,tileY+1)==5 then
        takePenalty("LOST")
      else
        ballX,ballY,velX,velY=prevX,prevY,-velX*.6,-velY*.6
        if abs(velX)<.1 and abs(velY)<.1 then
          -- Stuck against a tree: move it to a free neighbouring tile.
          local freeX,freeY=tileX,tileY
          for d=-1,1,2 do
            if mget(tileX+d,tileY)~=5 then freeX=tileX+d end
            if mget(tileX,tileY+d)~=5 then freeY=tileY+d end
          end
          ballX,ballY,velX,velY=freeX*8+4,freeY*8+4,0,0
        end
      end
      return
    elseif tile==6 then
      -- On the cup: drops in if slow, otherwise lips out sideways.
      local dx,dy=ballX-holeX,ballY-holeY
      if dx*dx+dy*dy<4 then
        if velX*velX+velY*velY<.2025 then inHole,velX,velY,state=true,0,0,4 return else ballX,ballY,velX,velY=prevX,prevY,-velY*.6,velX*.6 end
      end
    end
    local friction=TILE_FRICTION[tile+1] or .95
    velX=velX*friction*CLUBS[clubIndex+5]; velY=velY*friction*CLUBS[clubIndex+5]
  end

  -- Stopped. On the green, switch to the putting view: the green is drawn 5x
  -- larger with the cup at (64,30), and the aim starts at the cup.
  if not inAir and velX*velX+velY*velY<.01 then
    velX,velY=0,0
    if tile==0 or tile==6 then
      lastX,lastY=ballX,ballY
      ballX,ballY=clamp(64+(ballX-holeX)*5,12,116),clamp(30+(ballY-holeY)*5,12,116)
      aim,state=atan2(30-ballY,64-ballX),8
    else state=4 end
  end
end

-- Restore the stroke total kept in slot 0, unpack the hole list and the
-- expansion course, and show the title.
function _init()
  local saved=load(0)
  if saved then totalStrokes=tonumber(saved)or 0 end
  for holeMap in gmatch(BASE_COURSE,"[^,]+") do insert(baseHoles,holeMap) end
  loadExpansions(); courseType,state=0,6
end

-- One frame of game logic for the current state.
function _update()
  if state==6 then
    -- Title: left/right picks the course, up opens the expansion manager.
    if btnp(2) or btnp(3) then courseType=1-courseType end
    if btnp(0) then state=11 end
    if btnp(4) then
      if not(courseType==1 and #expHoles==0) then
        courseHoles=courseType==0 and baseHoles or expHoles
        coursePars=courseType==0 and BASE_PARS or expPars
        hole=1; loadHole(hole); state=0
      end
    end
  elseif state==0 then
    -- Aim and pick a club.
    if btn(2) then aim=aim-.04 end
    if btn(3) then aim=aim+.04 end
    if btnp(0) then club=club-1 end
    if btnp(1) then club=club+1 end
    club=(club-1)%4+1
    if btnp(4) then state,power,powerStep=1,0,3.5 end
  elseif state==1 or state==2 then
    if state==1 then
      -- Power meter bounces 0..100; A locks it, down cancels.
      power=power+powerStep
      if power>100 or power<0 then powerStep=-powerStep end
      if btnp(1) then state=0 end
      if btnp(4) then state,accuracy,accuracyStep=2,30,-3.5 end
    else
      -- Accuracy meter swings -30..30; A hits the ball. Off-centre hooks or
      -- slices the shot by up to .55 radians.
      accuracy=accuracy+accuracyStep
      if accuracy<-30 or accuracy>30 then accuracyStep=-accuracyStep end
      if btnp(1) then state=0 end
      if btnp(4) then
        holeStrokes=holeStrokes+1; lastX=ballX; lastY=ballY; penalty=nil
        local clubIndex=(club-1)*5
        local force=power*CLUBS[clubIndex+2]
        velX,velY,velZ=force*cos(aim-(accuracy/30)*.55),force*sin(aim-(accuracy/30)*.55),(power/100)*CLUBS[clubIndex+3]
        height,state,swingTimer=0.1,5,20
        sfx(0,0)
      end
    end
  elseif state==5 then
    -- Swing animation, then the ball flies.
    swingTimer=swingTimer-1; if swingTimer<=0 then state=3 end
  elseif state==3 then updateFlight()
  elseif state==4 then
    -- A after the ball stops: next hole if holed, otherwise hit again.
    if btnp(4) then
      if inHole then
        totalStrokes=totalStrokes+holeStrokes; totalPar=totalPar+coursePars[hole]
        save(0,tostring(totalStrokes))
        hole=hole+1; loadHole(hole)
      else state=0 end
    end
  elseif state==8 then
    -- Putting: aim.
    if btn(2) then aim=aim-.02 end
    if btn(3) then aim=aim+.02 end
    if btnp(4) then state,power,powerStep=9,0,2.5 end
  elseif state==9 then
    -- Putting: power meter, A putts.
    power=power+powerStep; if power>100 or power<0 then powerStep=-powerStep end
    if btnp(4) then
      holeStrokes=holeStrokes+1
      local force=(power/100)*5.5
      velX,velY,state=force*cos(aim),force*sin(aim),10
      sfx(0,0)
    end
  elseif state==10 then
    -- Putt rolling on the green: the slope pulls it sideways, walls bounce it.
    local speedSq=velX*velX+velY*velY
    if speedSq>.12 then velX=velX+greenSlope end
    ballX,ballY,velX,velY=ballX+velX,ballY+velY,velX*.91,velY*.91
    if ballX<8 or ballX>120 then velX,ballX=-velX*.4,clamp(ballX,8,120) end
    if ballY<8 or ballY>120 then velY,ballY=-velY*.4,clamp(ballY,8,120) end
    local dx,dy=ballX-64,ballY-30
    local distSq=dx*dx+dy*dy
    speedSq=velX*velX+velY*velY
    if distSq<25 then
      -- Over the cup: slow drops in, medium rolls round the rim, fast skips over.
      if speedSq<1.5 then inHole,velX,velY,state=true,0,0,4 return
      elseif speedSq<4.5 then
        local angle=atan2(dy,dx)
        ballX,ballY=64+cos(angle)*7,30+sin(angle)*7
        velX,velY=cos(angle)*.12,sin(angle)*.12
      end
    end
    if speedSq<.05 then
      -- Stopped: on the lip counts as holed. Otherwise map the ball back to
      -- the course; still on the green means putt again.
      velX,velY=0,0
      if distSq<30.25 then inHole,state=true,4 return end
      local courseX,courseY=holeX+(ballX-64)/5,holeY+(ballY-30)/5
      local tile=mget(flr(courseX/8),flr(courseY/8))
      if tile==0 or tile==6 then aim,state=atan2(30-ballY,64-ballX),8 else ballX,ballY,state=courseX,courseY,4 end
    end
  elseif state==11 then
    -- Expansion manager: A scans a card, left deletes the expansion course.
    if btnp(4) then scan_begin() state=12 end
    if btnp(1) then state=6 end
    if btnp(2) then save(1,"") save(2,"") save(3,"") loadExpansions() courseType,state=0,6 end
  elseif state==12 then
    -- Wait for the scan; keep whatever holes the card wrote.
    local data=scan_poll()
    if data==false then state=6
    elseif type(data)=="table" then
      for i=1,3 do if data[i] and data[i]~="" then save(i,data[i]) end end
      loadExpansions() state=6
    end
  elseif state==7 then
    -- Summary: A starts over.
    if btnp(4) then hole,totalStrokes,totalPar=1,0,0 save(0,"0") loadHole(1) state=6 end
  end
end

-- Print `text` centred on row `y` (6 px per character).
local function printCentered(text,y) print(text,64-(#text*3),y,1) end

-- Draw the screen for the current state.
function _draw()
  cls(0)
  local mode=state
  if mode==6 then
    printCentered("GLYPH GOLF",38)
    local courseName=courseType==0 and"BASE"or"EXP"
    if courseType==1 and #expHoles==0 then courseName="EMPTY" end
    printCentered("< "..courseName.." >",58)
    if frame()%30<20 then hint(43,78) print("PLAY",62,78,1) end
    printCentered("U:EXP",98)
  elseif mode==0 then
    -- Course map, ball and its shadow, status bar, aim line.
    map(0,0,0,0,16,16)
    pset(flr(ballX),flr(ballY),1)
    spr(1,flr(ballX)-4,flr(ballY)-flr(height)-4)
    rectf(0,0,128,10,0)
    print("H:"..hole.." P:"..coursePars[hole],2,2,1)
    print(CLUBS[(club-1)*5+1],54,2,1)
    print("W:"..windName,88,2,1)
    line(flr(ballX),flr(ballY),flr(ballX+cos(aim)*14),flr(ballY+sin(aim)*14),1)
  elseif mode==1 or mode==2 or mode==5 then
    -- First-person view down the aim line, horizon at y=70.
    line(0,70,127,70,1)

    -- Walk along the aim line a tile at a time to find the nearest tree
    -- (only within 5 tiles), the flag and the nearest sand or water.
    local flagDist,treeDist,hazardDist,hazardTile,rayX,rayY=-1,-1,-1,0,ballX,ballY
    local stepX,stepY=cos(aim)*8,sin(aim)*8
    for i=1,20 do
      rayX=rayX+stepX; rayY=rayY+stepY
      local tileX,tileY=flr(rayX/8),flr(rayY/8)
      if tileX<0 or tileX>15 or tileY<0 or tileY>15 then break end
      local tile=mget(tileX,tileY)
      if tile==5 and treeDist==-1 and i<=5 then treeDist=i*8
      elseif tile==6 and flagDist==-1 then flagDist=i*8
      elseif(tile==3 or tile==4)and hazardDist==-1 then hazardDist=i*8 hazardTile=tile end
    end

    -- Things further away are drawn smaller and closer to the horizon.
    if hazardDist>0 then
      local scale=clamp(30/hazardDist,.2,2.5)
      local halfW,hazardY=24*scale,70+15*scale
      if hazardTile==3 then
        rect(64-halfW,hazardY,halfW*2,3*scale,1)
        pset(64-halfW/2,hazardY+1.5*scale,1)
        pset(64+halfW/2,hazardY+1.5*scale,1)
      elseif hazardTile==4 then
        line(64-halfW*.8,hazardY,64+halfW*.8,hazardY,1)
        line(64-halfW*1.3,hazardY+3*scale,64+halfW*1.3,hazardY+3*scale,1)
      end
    end

    if treeDist>0 then
      local scale=clamp(50/treeDist,1,4)
      rectf(64-3*scale,70-16*scale,6*scale,16*scale,0)
      rect(64-3*scale,70-16*scale,6*scale,16*scale,1)
      circf(64,70-21*scale,10*scale,0)
      circ(64,70-21*scale,10*scale,1)
    end

    if flagDist>0 then
      local scale=clamp(30/flagDist,.1,2)
      local flagTop=70-20*scale
      line(64,70,64,flagTop,1)
      line(64,flagTop,64+10*scale,flagTop+3*scale,1)
      line(64+10*scale,flagTop+3*scale,64,flagTop+6*scale,1)
    end

    -- Golfer pose 0-5: backswing follows the power meter, then the swing.
    local pose=0
    if mode==1 or mode==2 then pose=flr(clamp(power,0,99)/34)
    elseif mode==5 then pose=3+flr((20-swingTimer)/7) end

    spr(8+pose*2,40,88)
    spr(9+pose*2,40,96)

    -- The club for each pose, 4 bytes per pose: hands x,y then club head x,y
    -- (the arms are drawn from the shoulder at 44,92).
    local anim="\46\98\60\112\36\94\24\80\34\82\46\68\46\98\62\112\54\90\68\76\48\80\34\72"
    local at=pose*4+1
    local handX,handY,headX,headY=string.byte(anim,at,at+3)
    line(44,92,handX,handY,1)
    line(handX,handY,headX,headY,1)

    -- The ball on the tee, or leaving it during the swing.
    if mode==1 or mode==2 then circf(60,112,1,1)
    elseif mode==5 then
      local t=1.0-(swingTimer/20)
      local ballFx=60+4*t-accuracy*t*.5
      if t<.5 then circf(ballFx,112-42*t,2,1) else pset(flr(ballFx),flr(112-42*t),1) end
    end

    -- Meter bar along the bottom: power line, then power fill and accuracy line.
    if mode<5 then
      rectf(0,112,128,16,0)
      rect(10,115,108,8,1)
      line(64,114,64,124,1)
      if mode==1 then line(10+power,115,10+power,123,1)
      elseif mode==2 then rectf(10,115,power,8,1) line(64+accuracy,114,64+accuracy,124,1) end
      if frame()%45<35 then print("D:CANCEL",24,15,1) end
      print(CLUBS[(club-1)*5+1],10,106,1)
    end
  elseif mode>=8 and mode<=10 then
    -- Putting green: slope lines, the cup and flag at (64,30), the ball.
    rect(6,6,122,122,1)
    local tilt=greenSlope*350
    for gy=20,110,18 do line(8,flr(gy-tilt),120,flr(gy+tilt),1) end
    circ(64,30,5,1)
    circf(64,30,4,0)
    line(64,30,64,14,1)
    line(64,14,72,18,1)
    line(72,18,64,22,1)
    circf(flr(ballX),flr(ballY),2,1)
    if mode==8 then
      line(flr(ballX),flr(ballY),flr(ballX+cos(aim)*26),flr(ballY+sin(aim)*26),1)
      print("AIM",58,112,1)
    elseif mode==9 then
      rectf(20,112,88,8,0) rect(20,112,88,8,1) rectf(20,112,power*.88,8,1)
    end
  elseif mode==3 or mode==4 then
    -- Course map with the ball in flight (sprite raised by its height).
    map(0,0,0,0,16,16)
    pset(flr(ballX),flr(ballY),1)
    spr(1,flr(ballX)-4,flr(ballY)-flr(height)-4)
    if mode==4 then
      rectf(20,44,88,38,0)
      rect(20,44,88,38,1)
      if inHole then
        print("HOLE!",50,48,1)
        local diff=holeStrokes-coursePars[hole]
        print(SCORE_NAMES[diff+3] or(holeStrokes.." STRK"),24,58,1)
      elseif penalty then print(penalty.."!",44,52,1)
      else print("STOPPED",36,52,1) end
      print("STRK: "..holeStrokes,24,68,1)
    end
  elseif mode==11 then
    rect(8,24,112,80,1)
    print("EXP MANAGER",34,30,1)
    hint(14,52) print("SCAN",33,52,1)
    print("L:DELETE",14,68,1)
    print("D:TITLE",14,84,1)
  elseif mode==12 then
    rect(10,40,108,48,1)
    print("SCANNING...",14,54,1)
    if frame()%30<15 then print(".",94,54,1) end
  elseif mode==7 then
    rect(4,4,120,120,1)
    print("SUMMARY",46,16,1)
    line(12,26,116,26,1)
    print("PAR: "..totalPar,16,40,1)
    print("STROKES: "..totalStrokes,16,54,1)
    local diff=totalStrokes-totalPar
    print("SCORE: "..(diff>0 and"+"or"")..(diff==0 and"0"or diff),16,74,1)
    line(12,92,116,92,1)
    hint(34,104) print("RESTART",53,104,1)
  end
end
