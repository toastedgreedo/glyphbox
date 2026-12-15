-- CHESS: you play White against a one-move-lookahead AI playing Black.
--
-- The board is a flat array of 64 squares, index 1 = top-left (a8),
-- 64 = bottom-right (h1). Each square holds 0 (empty) or a piece code:
-- 1 pawn, 2 knight, 3 bishop, 4 rook, 5 queen, 6 king. White pieces are
-- positive, Black pieces negative, so `board[i]*side > 0` means "my piece".
--
-- Game state lives in the file-level locals below. Each frame _update either
-- plays a move animation, runs the pause menu, reads the player's cursor, or
-- lets the AI score one candidate move (so the AI's thinking is spread over
-- several frames instead of freezing the console).

-- Move offsets per piece code. Knights jump; bishops, rooks and queens slide
-- along these directions; the king steps once in each.
local DIRS={ {}, {-17,-15,-10,-6,6,10,15,17}, {-9,-7,7,9}, {-8,8,-1,1}, {-8,8,-1,1,-9,-7,7,9}, {-8,8,-1,1,-9,-7,7,9} }
-- Material value per piece code, used by the AI to score a position.
local VALUE={10,30,30,50,90,900}

local board        -- 64 squares, see above
local turn         -- 1 = White (player) to move, -1 = Black (AI)
local cursor       -- square under the player's cursor
local selected     -- square of the picked-up piece, 0 = none
local holdFrames   -- frames BTN_A has been held (45 opens the pause menu)
local gameOver     -- 0 = playing, 1 White won, -1 Black won, 2 stalemate/draw
local hasMoved     -- hasMoved[square] = true once a piece left that square (castling rights)
local pauseItem    -- 0 = not paused, 1 RESUME, 2 RESIGN, 3 DRAW
local anim         -- the move being animated, or nil
local aiThinking   -- true while the AI is working through its move list
local aiMoves      -- the AI's legal moves, each {s=from, d=to, v=score}
local aiIndex      -- next move in aiMoves to score
local aiBest       -- best move scored so far

-- Start a new game.
function _init()
  board={}
  -- Back rank, pawns, four empty rows, pawns, back rank (piece codes as digits).
  local setup="4235632411111111000000000000000000000000000000001111111142356324"
  for i=1,64 do local piece=setup:byte(i)-48 board[i]=i<17 and -piece or piece end
  turn,cursor,selected,holdFrames,gameOver,hasMoved,pauseItem=1,36,0,0,0,{},0
end

-- All squares the piece on `from` can move to, ignoring whether that would
-- leave its own king in check.
local function pseudoMoves(from)
  local moves,piece={},board[from]
  if piece==0 then return moves end
  local side,kind,col=piece>0 and 1 or -1,abs(piece),(from-1)%8
  -- Try one step to square `to`, which should be near column `fromCol` (this
  -- stops moves wrapping round the board edge). Adds the move if the square is
  -- empty or an enemy; returns true when the square was empty, so a sliding
  -- piece can keep going.
  local function try(to,fromCol)
    if to>0 and to<65 and abs((to-1)%8-fromCol)<3 then
      local target=board[to] if target*side<=0 then table.insert(moves,to) return target==0 end
    end
  end
  if kind==1 then
    -- Pawn: one step forward, two from its starting rank, diagonal captures.
    local step=side==1 and -8 or 8
    if board[from+step]==0 then
      table.insert(moves,from+step)
      if (side==1 and from>48 or side==-1 and from<17) and board[from+step*2]==0 then table.insert(moves,from+step*2) end
    end
    for _,offset in ipairs({step-1,step+1}) do
      local to=from+offset
      if to>0 and to<65 and abs((to-1)%8-col)<2 and board[to]*side<0 then table.insert(moves,to) end
    end
  elseif kind==2 or kind==6 then
    -- Knight and king: single steps.
    for _,offset in ipairs(DIRS[kind]) do try(from+offset,col) end
    if kind==6 and not hasMoved[from] then
      -- Castling: the rook on `rook` is unmoved and the squares between are
      -- empty (e1..e3); the king lands on `dest`.
      local function castle(rook,e1,e2,e3,dest) if board[rook]==side*4 and not hasMoved[rook] and board[e1]==0 and board[e2]==0 and board[e3]==0 then table.insert(moves,dest) end end
      if side==1 and from==61 then castle(64,62,63,63,63) castle(57,58,59,60,59) elseif side==-1 and from==5 then castle(8,6,7,7,7) castle(1,2,3,4,3) end
    end
  else
    -- Bishop, rook, queen: slide until blocked.
    for _,offset in ipairs(DIRS[kind]) do
      local at,atCol=from,col
      while try(at+offset,atCol) do at=at+offset atCol=(at-1)%8 end
    end
  end
  return moves
end

-- True if `side`'s king is attacked.
local function inCheck(side)
  local king=0 for i=1,64 do if board[i]==side*6 then king=i break end end
  for i=1,64 do if board[i]*side<0 then for _,to in ipairs(pseudoMoves(i)) do if to==king then return true end end end end
end

-- The moves of the piece on `from` that don't leave its own king in check
-- (each is tried on the board and then undone).
local function legalMoves(from)
  local moves,piece,side={},board[from],board[from]>0 and 1 or -1
  for _,to in ipairs(pseudoMoves(from)) do
    local captured=board[to] board[to],board[from]=piece,0
    if not inCheck(side) then table.insert(moves,to) end
    board[from],board[to]=piece,captured
  end
  return moves
end

-- Make the move from `from` to `to` (moving the rook too when castling) and
-- start its animation. Squares are 16 px; pieces are drawn 4 px in.
local function makeMove(from,to)
  hasMoved[from]=true
  if abs(board[from])==6 and abs(to-from)==2 then
    if to==63 then board[62],board[64],hasMoved[64]=board[64],0,true end
    if to==59 then board[60],board[57],hasMoved[57]=board[57],0,true end
    if to==7 then board[6],board[8],hasMoved[8]=board[8],0,true end
    if to==3 then board[4],board[1],hasMoved[1]=board[1],0,true end
  end
  -- p piece, s/d from/to squares, x,y start and X,Y end pixels,
  -- t progress 0..1, f frame count, c true if the move is a capture.
  anim={p=board[from],d=to,s=from,x=((from-1)%8)*16+4,y=flr((from-1)/8)*16+4,X=((to-1)%8)*16+4,Y=flr((to-1)/8)*16+4,t=0,f=0,c=board[to]~=0}
  board[to],board[from]=board[from],0
end

-- One frame of game logic.
function _update()
  -- Game over: A starts a new game.
  if gameOver~=0 then if btnp(4) then _init() end return end
  -- Pause menu: up/down picks, A confirms (RESIGN = Black wins, DRAW = 2).
  if pauseItem>0 then
    if btnp(0) and pauseItem>1 then pauseItem=pauseItem-1 end
    if btnp(1) and pauseItem<3 then pauseItem=pauseItem+1 end
    if btnp(4) then gameOver,pauseItem=(pauseItem==2 and -1 or (pauseItem==3 and 2 or 0)),0 end return
  end
  -- Holding A for 1.5 s opens the pause menu.
  if btn(4) then holdFrames=holdFrames+1 if holdFrames==45 then pauseItem=1 end else holdFrames=0 end

  -- A move is sliding across the board: play its sound and wait for it.
  if anim then
    local f=anim.f
    if anim.c then
      if f==0 then sfx(0,60,6,0,3) elseif f==3 then sfx(0,64,6,0,3) elseif f==6 then sfx(0,67,6,0,3) elseif f==9 then sfx(0,72,6,0,6) end
    else if f==0 then sfx(0,55,4,1,4) end end
    anim.f=f+1 anim.t=anim.t+(anim.c and .08 or .15)
    if anim.t>=1 then anim=nil end return
  end

  -- No legal moves for the side to play: checkmate or stalemate.
  if not aiThinking then
    local count=0 for i=1,64 do if board[i]*turn>0 then count=count+#legalMoves(i) end end
    if count==0 then gameOver=inCheck(turn) and -turn or 2 return end
  end

  if turn==1 then
    -- Player: move the cursor, A picks up a piece then puts it down.
    if btnp(0) and cursor>8 then cursor=cursor-8 end
    if btnp(1) and cursor<57 then cursor=cursor+8 end
    if btnp(2) and (cursor-1)%8>0 then cursor=cursor-1 end
    if btnp(3) and (cursor-1)%8<7 then cursor=cursor+1 end
    if btnp(4) then
      if selected==0 then if board[cursor]>0 then selected=cursor end else
        local legal=false for _,to in ipairs(legalMoves(selected)) do if to==cursor then legal=true break end end
        if legal then makeMove(selected,cursor) selected,turn=0,-1 else selected=board[cursor]>0 and cursor or 0 end
      end
    end
  else
    if not aiThinking then
      -- AI, first frame: list every legal Black move.
      aiMoves={} for i=1,64 do if board[i]<0 then for _,to in ipairs(legalMoves(i)) do table.insert(aiMoves,{s=i,d=to,v=9999}) end end end
      aiThinking,aiIndex,aiBest=true,1,nil
    else
      if aiIndex<=#aiMoves then
        -- AI, one move per frame: try it, find White's best reply by material
        -- (positive = good for White), and keep the move whose best reply is
        -- lowest. A little randomness breaks ties.
        local move=aiMoves[aiIndex]
        local captured,whiteBest=board[move.d],-9999
        board[move.d],board[move.s]=board[move.s],0
        for i=1,64 do
          if board[i]>0 then
            for _,reply in ipairs(pseudoMoves(i)) do
              local taken=board[reply] board[reply],board[i]=board[i],0
              local score=0 for j=1,64 do local piece=board[j] if piece~=0 then score=score+(piece>0 and VALUE[piece] or -VALUE[abs(piece)]) end end
              if score>whiteBest then whiteBest=score end
              board[i],board[reply]=board[reply],taken
            end
          end
        end
        board[move.s],board[move.d]=board[move.d],captured
        move.v=whiteBest+(rnd(10)/100.0) if not aiBest or move.v<aiBest.v then aiBest=move end aiIndex=aiIndex+1
      else if aiBest then makeMove(aiBest.s,aiBest.d) end turn,aiThinking=1,false end
    end
  end
end

-- Draw the board, cursor, moving piece and any menu.
function _draw()
  cls(0)
  -- Checkerboard and pieces. Sprites 0-5 are White's pieces, 6-11 Black's.
  for i=0,63 do
    local col,row=i%8,flr(i/8)
    if (col+row)%2==0 then rectf(col*16,row*16,16,16,1) end
    local piece=board[i+1]
    if piece~=0 and (not anim or i+1~=anim.d) then
      local px,py=col*16+4,row*16+4
      rectf(px-1,py-1,10,10,0) spr((piece>0 and piece-1 or -piece+5),px,py)
    end
  end
  -- Double frame round the selected piece.
  if selected~=0 then local x,y=((selected-1)%8)*16,flr((selected-1)/8)*16 rect(x,y,16,16,1) rect(x+2,y+2,12,12,1) end
  if not anim then
    -- Blinking cursor.
    if frame()%30<15 then local x,y=((cursor-1)%8)*16,flr((cursor-1)/8)*16 rect(x,y,16,16,1) rect(x+1,y+1,14,14,0) end
  else
    -- The moving piece, between its start and end squares.
    local x,y=flr(anim.x+(anim.X-anim.x)*anim.t),flr(anim.y+(anim.Y-anim.y)*anim.t)
    rectf(x-1,y-1,10,10,0) spr((anim.p>0 and anim.p-1 or -anim.p+5),x,y)
  end
  -- Spinner while the AI thinks.
  if turn==-1 and not anim and gameOver==0 then
    local spin={"|","/","-","\\"} rectf(0,114,40,14,0) rect(0,114,40,14,1) print("AI "..spin[flr(frame()/4)%4+1],4,118,1)
  end
  if pauseItem>0 then
    rectf(32,36,64,56,0) rect(32,36,64,56,1)
    print("PAUSE",54,42,1) print("RESUME",48,56,1) print("RESIGN",48,68,1) print("DRAW",48,80,1) print(">",40,44+(pauseItem*12),1)
  end
  if gameOver~=0 then
    rectf(20,50,88,28,0) rect(20,50,88,28,1)
    print((gameOver==1 and "WHITE WINS!" or (gameOver==-1 and "BLACK WINS!" or "STALEMATE!")),32,56,1) hint(34,68) print("RESTART",53,68,1)
  end
end
