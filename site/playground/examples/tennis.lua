-- TIEBREAK 10IS: a one-set tiebreak against the AI, first to 7 points and
-- 2 clear. You play the near side of the court.
--
-- The court is seen in perspective. Positions are court coordinates:
-- x across (10..117), depth from your baseline (0) to the AI's (100), net
-- at depth 62. project() turns a court position into screen x, y and a size
-- scale. The ball also has a height above the court.
--
-- state: -1 title, 0 waiting to serve, 1 rally, 2 point over, 3 match over.

local state
local playerScore,aiScore
local playerX,playerDepth,aiX,aiDepth
local aiHomeDepth          -- where the AI waits: 96 at the baseline, 65 at the net
local ballX,ballDepth,ballHeight,velX,velDepth,velHeight
local bounces,bounceSide   -- bounces in a row on one side (0 yours, 1 the AI's)
local lastHitter           -- 0 you, 1 the AI
local playerSwing,aiSwing  -- frames left in a swing (also stops the AI hitting twice)
local chimeNotes,chimeTimer

-- chime(notes): play a short run of notes on channel 1, one every 4 frames
local function chime(notes) chimeNotes,chimeTimer=notes,0 end

-- Award the point to `winner` (1 you, 2 the AI) and check for the match.
local function endPoint(winner)
  if winner==1 then playerScore=playerScore+1 else aiScore=aiScore+1 end
  if (playerScore>=7 or aiScore>=7) and abs(playerScore-aiScore)>=2 then
    state=3 chime(winner==1 and {72,76,79,84} or {67,63,60,55})
  else
    state=2 chime(winner==1 and {72,79} or {67,60})
  end
end

-- Court position to screen x, y and scale (1 at your baseline, smaller far away).
local function project(x,depth)
  return 10+depth*.22+(x-10)*(1-depth*.00402), 112-depth*.88, 1-depth*.0072
end

-- New match.
function _init()
  state,playerScore,aiScore,playerX,playerDepth,aiX,aiDepth,aiHomeDepth=-1,0,0,80,10,64,96,96
  ballX,ballDepth,ballHeight,velX,velDepth,velHeight=80,10,0,0,0,0
  bounces,bounceSide,lastHitter,playerSwing,aiSwing=0,2,0,0,0
  chimeNotes,chimeTimer={},0
end

-- One frame: chime, movement, serving, ball flight, bounces, hits and the AI.
function _update()
  if #chimeNotes>0 then
    if chimeTimer%4==0 then sfx(1,table.remove(chimeNotes,1),5,1,5) end
    chimeTimer=chimeTimer+1
  end

  if state==-1 then
    if btnp(4) then state=0 end
    return
  end

  -- Move your player (up = towards the net).
  if btn(2) then playerX=playerX-2.2 end
  if btn(3) then playerX=playerX+2.2 end
  if btn(0) then playerDepth=playerDepth+1.76 end
  if btn(1) then playerDepth=playerDepth-1.76 end
  playerX,playerDepth = clamp(playerX,14,113),clamp(playerDepth,2,48)

  if state~=1 then
    if btnp(4) then
      if state==3 then _init() return end
      -- Tiebreak serving: you serve first, then it changes every two points.
      local playerServes=(playerScore+aiScore+1)%4<2
      if state==2 then
        -- Set up the next point: the server stands behind the ball.
        state,playerX,aiX,playerDepth,aiDepth,aiHomeDepth,ballX = 0,64,64,10,96,96,(playerScore+aiScore)%2==0 and 80 or 48
        if playerServes then playerX,ballDepth=ballX,10 else aiX,ballDepth=ballX,96 end
      else
        -- Serve: the ball goes up and across the court.
        state,bounces,bounceSide,playerSwing,aiSwing,ballHeight,velHeight = 1,0,2,20,20,0,2.8
        local dir=ballX>64 and -1.2 or 1.2
        if playerServes then ballDepth,velDepth,velX,lastHitter=playerDepth,2.5,dir,0 else ballDepth,velDepth,velX,lastHitter=aiDepth,-1.85,dir,1 end
      end
    end
    return
  end

  if playerSwing>0 then playerSwing=playerSwing-1 end
  if aiSwing>0 then aiSwing=aiSwing-1 end

  -- MANUAL SWING MECHANIC: Pressing A triggers an 18-frame active swing state
  if playerSwing==0 and btnp(4) then playerSwing=18 end

  ballX,ballDepth,ballHeight,velHeight = ballX+velX, ballDepth+velDepth, ballHeight+velHeight, velHeight-0.22

  if ballHeight<=0 then
    ballHeight=0
    -- Out: if it hadn't bounced, the hitter loses; else whoever's side it bounced on.
    if ballX<10 or ballX>117 or ballDepth<0 or ballDepth>100 then endPoint(2-(bounces==0 and lastHitter or bounceSide)) return end

    -- Two bounces on one side lose the point for that side.
    local side=ballDepth<62 and 0 or 1
    if side==bounceSide then bounces=bounces+1 else bounces,bounceSide=1,side end
    if bounces>=2 then endPoint(side==0 and 2 or 1) return end

    velHeight=-velHeight*0.62
    if velHeight<0.4 then velHeight=0 end
    sfx(0,18,2,0,3)
  end

  -- Into the net: the hitter loses.
  if ballDepth>=61 and ballDepth<=64 and ballHeight<5 then endPoint(velDepth>0 and 2 or 1) return end

  if ballHeight<14 then
    -- PLAYER HIT: Requires active swing (playerSwing>0) and AI was the last hitter (lastHitter==1)
    if playerSwing>0 and lastHitter==1 and ballDepth<62 and abs(ballX-playerX)<16 and abs(ballDepth-playerDepth)<10 then
      -- Aim with left/right; up hits flat and fast, down a high lob.
      velX=(64-playerX)*0.025
      if btn(2) then velX=velX-1.8 elseif btn(3) then velX=velX+1.8 end

      if btn(0) then velDepth,velHeight = 2.1+abs(velDepth)*0.2, 1.8
      elseif btn(1) then velDepth,velHeight = 1.1+abs(velDepth)*0.1, 4.2
      else velDepth,velHeight = 1.6+abs(velDepth)*0.3, 2.6 end

      lastHitter,bounces = 0,0 sfx(0,30,4,1,5)

    -- AI HIT: aims at a random x; usually goes back to the baseline after,
    -- sometimes rushes the net.
    elseif aiSwing==0 and ballDepth>62 and abs(ballX-aiX)<14 and abs(ballDepth-aiDepth)<10 and (bounces>0 or aiDepth<80) then
      velX,velDepth,velHeight = (28+rnd(72)-ballX)*0.05, -(1.5+rnd(12)*0.1), 1.4+rnd(12)*0.1
      lastHitter,aiSwing,bounces = 1,18,0 sfx(0,30,4,1,5)
      aiHomeDepth=rnd(10)>1 and 96 or 65
    end
  end

  -- AI movement: run to where the ball will cross its depth, at limited speed.
  local aiTargetX, aiTargetDepth = 64, aiHomeDepth
  if velDepth>0 then
    aiTargetX=ballX+velX*((aiDepth-ballDepth)/velDepth)
    if ballDepth>45 then aiTargetDepth=ballDepth+velDepth*14 end
  end

  aiX,aiDepth = clamp(clamp(aiTargetX,14,113), aiX-2.4, aiX+2.4), clamp(clamp(aiTargetDepth,65,aiHomeDepth), aiDepth-1, aiDepth+1)
end

-- Draw the court, both players (sprites 2-3 while swinging), the ball with
-- its shadow, and the score.
function _draw()
  cls(0)

  if state==-1 then
    print("TIEBREAK 10IS", 26, 50, 1)
    print("Gureedo 2026", 26, 110, 1)
    if frame()%60<40 then hint(40,65) print("START",59,65,1) end
    return
  end

  -- Court lines and the net.
  line(10,112,32,24,1) line(117,112,96,24,1)
  line(10,112,117,112,1) line(32,24,96,24,1)
  line(64,112,64,24,1)
  line(17,84,110,84,1)
  line(28,39,99,39,1)
  rectf(16,57,96,3,1)

  local aiSprite, aiScreenX, aiScreenY = aiSwing>0 and 2 or 0, project(aiX, aiDepth)
  spr(aiSprite, aiScreenX-4, aiScreenY-16)
  spr(aiSprite+1, aiScreenX-4, aiScreenY-8)

  local playerSprite, playerScreenX, playerScreenY = playerSwing>0 and 2 or 0, project(playerX, playerDepth)
  spr(playerSprite, playerScreenX-4, playerScreenY-16)
  spr(playerSprite+1, playerScreenX-4, playerScreenY-8)

  -- Shadow on the court, ball raised by its height.
  local ballScreenX, ballScreenY, scale = project(ballX, ballDepth)
  pset(ballScreenX,ballScreenY,1) pset(ballScreenX+1,ballScreenY,1)
  circf(ballScreenX,ballScreenY-ballHeight*scale*1.5, scale*2<1 and 1 or scale*2, 1)

  print(playerScore.."-"..aiScore,52,2,1)

  if state==0 then
    print((playerScore+aiScore+1)%4<2 and "P1 SERVE" or "AI SERVE", 40, 10, 1)
  elseif state>1 then
    print(state==2 and "POINT!" or (playerScore>aiScore and "YOU WIN!" or "AI WINS!"), 40, 10, 1)
    hint(31,115) print("CONTINUE",50,115,1)
  end
end
