--- KnoxScorpia -- 스콜피아(등에서 스파이크가 자란 특수좀비) 공용 상수 (B42)
---
--- [동작] (2026-12-29 사용자 결정. "임시값" 표시가 있는 수치는 아직 확정 아님. 인게임 미검증)
---   걷기     : 평소에는 짧은 걷기로만 다닌다. 초당 약 1.0칸 (AnimSets walktoward/KnoxScorpia_Walk.xml).
---   스트라이드 : 어그로가 끌려 플레이어나 소리 쪽으로 갈 때만 쓴다. 스파이크를 앞 땅에 꽂고 그네 타듯 매달려
---              한 번에 8칸을 1.5초에 넘어간다. 쿨타임 6초는 동작이 끝난 뒤부터 센다.
---              목표가 C.STRIDE_MIN_GOAL 칸 안이거나 앞길이 막혔으면 쓰지 않고 걷는다 (목표를 지나치거나 벽을 뚫지 않게).
---              하는 중에 맞아서 비틀거리면 끊긴다.
---   버티기   : 넘어지지 않는 좀비. 넘어질 판정이 나면 스파이크를 땅에 박고 버틴 뒤 다시 선다 (밀치기·무기·느린 차).
---              뒤에서 맞으면 BraceFront(앞으로 쏠림), 그 밖에는 BraceBack(뒤로 쏠림).
---              버티는 동안 맞은 피해는 다 들어가고, 끝날 때까지 다시 비틀거리지 않는다.
---              넘어질 판정이 아닌 비틀거림은 바닐라 그대로다.
---   반격     : 정면에서 밀치면 넘어질 판정이 아니어도 나온다. 뒤로 버티면서 왼팔 하박으로 얼굴을 막고, 민 사람 쪽으로
---              오른팔 뼈날을 목 높이로 내지른다 (다 뻗는 때 C.COUNTER_HIT_MS). 정면에서 무기로 때리는 것은 그대로 맞는다.
---              다 뻗은 순간 날이 닿는 자리에 있으면 누구든 맞는다 (민 사람이 아니어도). 그 전에 물러나거나 비키면 빗나간다.
---              피해: 전체 체력 -C.COUNTER_HEALTH + 상처 한 곳(C.COUNTER_DEEP % 깊은 상처, 나머지 찢어진 상처) + 비틀거림.
---              좀비 감염 없음. 옷 방어 없음.
---   차       : 부딪힌 속도가 C.CAR_FALL_SPEED 이상이면 바닐라대로 날아가 넘어지고, 느리면 버틴다.
---   기어가기 : 다리를 못 쓰게 되면(바닐라 판정) 그때는 넘어져서 긴다. 왼손과 스파이크로 기며 일반 크롤러의 두 배 속도다
---              (AnimSets/zombie-crawler/*/KnoxScorpia_Crawl*.xml).
---   물기     : 바닐라 그대로 (0.72칸까지).
---   중거리 공격: 표적이 C.MID_MIN ~ C.MID_MAX 칸이면 둘 중 하나를 무작위로 쓴다 (2026-12-30 사용자 결정. 이름은 임시).
---              Lash(올려치기)  : 스파이크를 몸에 한 바퀴 감고 기다리다가 왼쪽 아래에서 오른쪽 위로 채찍처럼 쳐올린다.
---              Slam(내려찍기)  : 스파이크를 등 뒤로 넘겼다가 앞 땅에 채찍처럼 내려찍는다.
---              준비하며 표적을 따라보다가 C.MID_AIM_MS 에 표적이 서 있던 자리로 고정하고, C.MID_HIT_MS 에 그 자리에 있는 사람이 맞는다.
---              둘은 보이는 것만 다르고 노리는 사람·피해·맞은 반응·콤보가 전부 같다 (12-30 사용자 결정).
---              벽과 닫힌 문, 담장에 막힌다 (스팅과 달리 담장을 못 뚫는다). 누웠거나 일어나는 중인 사람도 노리고 맞힌다 (넘어지는 중인 사람은 안 맞는다). 준비 중에 스콜피아가 비틀거리면 끊긴다.
---              맞은 사람: 뒤로 C.MID_THROW 칸 밀려나며 넘어진다. 일어나는 것은 바닐라 그대로다.
---              피해: 전체 체력 -C.MID_HEALTH. 상처(긁힘 C.MID_SCRATCH %, 나머지 찢어진 상처)는 그 부위 옷의 긁힘 방어도만큼 막힌다. 좀비 감염 없음.
---   두드리기 : 바닐라 두드리기(thump) 동작은 나오지 않는다. 문·창문·담장·건축물에 막히면 그쪽으로 내려찍기(Slam)를 쓴다 (12-31 사용자 결정. 컬티스트의 벽 스파우트와 같다).
---              표적이 없어도(소리를 쫓던 중) 쓴다. 닿는 때(C.MID_HIT_MS)에 서버가 보는 쪽 면의 맨 앞 장애물 하나를 부순다 (12-31 사용자 결정: 한 번에 하나씩. 바리케이드 -> 문. 건물 벽은 제외).
---              그 전에 비틀거려 끊기면 안 부서진다. 중거리 공격 쿨타임과 상관없이 쓰고, 쿨타임을 새로 걸지도 않는다. 기는 스콜피아는 바닐라대로 두드린다.
---   콤보     : (12-30 사용자 결정)
---              1) 스팅 -> 올려베기로 쓰러짐 -> 중거리 공격: 쓰러진 사람도 노리므로 저절로 이어진다.
---              2) 중거리 공격에 맞아 넘어짐 -> 스팅: 맞히고 C.COMBO_CUT_MS 뒤에 남은 동작을 끊고 바로 스팅으로 잇는다. 워닝은 줄이지 않는다 (1.95초. 12-30 사용자),
---                 그래서 맞은 때부터 약 3.1초, 막 일어난 때에 닿는다. 누워 있는지는 스파이크를 놓는 순간에 본다. 바로 이을 수 없으면(쿨타임, 벽) 동작을 끝까지 하고 C.COMBO_MS 안에 그 사람에게 스팅을 쓴다.
---   스팅     : 스파이크로 멀리 있는 플레이어를 찔러 끌고 온다. 워닝 -> 피어스 -> 리트리브 (2026-12-30 사용자 결정).
---              워닝    : 스파이크를 올가미처럼 머리 위로 돌리며 경고음을 낸다. 그동안 표적을 따라본다.
---              피어스  : 스파이크를 놓는 순간(C.STING_AIM_MS)까지 표적을 따라보다가 그때 서 있던 자리로 고정한다. C.STING_HIT_MS 에 그 자리에 있는 사람이 맞는다.
---                        (12-30 사용자: 시작할 때 고정하면 걷기만 해도 피해진다. 고정 뒤 0.2초라 걷는 사람(0.39칸)은 맞고 달리는 사람(0.76칸)은 피한다)
---                        벽과 닫힌 문에는 막힌다. 총이나 창으로 건너편을 칠 수 있는 담장(철망·철창살, 낮은 담장)은 뚫고 지나간다. 창문도 지나가고, 닫힌 유리창이면 깬다. 판자 3장부터와 철판으로 막은 창문에는 막힌다 (12-31 사용자 결정). 차에 탄 사람과 넘어지는 중인 사람은 안 맞는다.
---              누운 사람: 누웠거나 앉았거나 일어나기 시작한 지 C.LOW_UP_MS 가 안 된 사람에게는 바닥을 찍는다 (12-30 사용자). 스파이크를 놓는 순간에 정하고, 겨누는 곳은 좌표가 아니라 가슴이다.
---                        맞으면 앉은 채 끌려온다. 중간에 풀려나면 뒤로 도로 누웠다가 일어난다. 나머지(끌리는 거리, 챔질, 피해)는 선 사람과 같다.
---                        빗나가면 땅에 박혔다가 거둔다. 서 있는 사람에게 쏜 스파이크는 누운 사람 위로 지나간다.
---              맞은 쪽 : 등을 보이고 있었거나 다른 쪽을 보고 누워 있었으면 C.STING_TURN_MS 동안 스콜피아 쪽으로 돌아간다. 엎드려 있었으면 굴러서 등으로 눕는다. 맞는 순간 비명을 지른다 (C.STING_SCREAM).
---              리트리브: 빗나가면 스파이크만 거둔다. 맞으면 어디서 맞았든 C.STING_DRAG 칸을 끌고 오려 한다.
---              마무리  : 다 끌려오기 전에 앞 C.STING_YANK 칸에 들어오면(= 맞은 거리가 C.STING_MELEE 칸 안. 12-30 사용자 결정) 그 순간 스파이크를 뒤로 확 빼 공중으로 띄우고(챔질. 그때 스파이크가 뽑힌다),
---                        포물선으로 날아오는 사람을 오른팔 뼈날로 올려 벤다 (C.slashHitMs). 맞은 사람은 스콜피아에게서 2칸 떨어진 자리까지 날아가 쓰러진다 (12-30 사용자: 5칸은 너무 멀다). 벽에 막히면 거기까지만 날아간다.
---              취소    : 그보다 멀리서 맞았으면 C.STING_DRAG 칸을 다 끌려온 자리에서, 끌려오는 길이 막혔으면 막힌 자리(앞 C.STING_CLOSE 칸보다 안으로는 안 온다)에서
---                        바닐라 밀기를 하며 스파이크에서 벗어난다 (챔질이 시작되는 칸보다 늘 바깥이다).
---                        담장이나 창문 너머에서 맞은 사람은 마무리까지 가지 않는다. 거리와 상관없이 C.STING_DRAG 칸까지 끌려오되, 담장이나 창문에 닿으면 그 앞에서 풀려난다 (12-31 사용자 결정).
---                        스콜피아는 당기던 힘이 풀려 뒤로 넘어질 뻔하다가 스파이크로 뒷바닥을 짚고 버틴다 (StingRecoil).
---              끌려오는 사람: 풀려나거나 쓰러질 때까지 아무것도 못 한다. 벗어날 방법은 동료가 스콜피아를 휘청이게 하는 것뿐이다.
---                        다른 좀비에게 맞으면 피해는 그대로 들어가지만 피격 동작은 나오지 않는다 (바닐라 bumped + BumpFall 상태에는 피격으로 가는 길이 없다).
---                        죽으면 스파이크에서 떨어져 바닐라대로 쓰러진다.
---              끊김    : 워닝부터 끌어오는 중까지 스콜피아가 맞아서 비틀거리거나 버티게 되면 끊기고, 끌려오던 사람은 놓인다.
---                        거두기·마무리·반동 버티기 중에는 피해만 받고 비틀거리지 않는다.
---              피해    : 찔리면 전체 체력 -C.STING_HEALTH + 상처 한 곳(C.STING_DEEP % 깊은 상처, 나머지 찢어진 상처). 옷 방어 없음.
---                        마무리에 맞으면 -C.SLASH_HEALTH + 상처 하나(C.SLASH_DEEP % 깊은 상처, 나머지 찢어진 상처)가 더 들어간다. 이 상처는 그 부위 옷의 긁힘 방어도만큼 막힌다.
---                        둘 다 좀비 감염 없음. 돌리는 스파이크에는 피해가 없다.
---
--- [권위 분리]
---   * 스트라이드 판단·이동·버티는 동안의 이동 고정은 소유 클라 (client/KnoxVariants/scorpia.lua).
---   * 넘어짐 막기와 동작 클립은 모든 클라가 각자 한다. 넘어짐 판정은 피격 패킷으로 모든 클라에 온다.
---   * 밀치기는 때린 사람의 클라가 넘어짐 판정을 끄므로 그 클라가 버티기나 반격을 시작하고 서버에 알린다.
---   * 반격에 맞았는지는 각 클라가 자기 플레이어만 자기 화면 기준으로 판정하고(비틀거림도 그 자리에서) 서버에 알린다.
---   * 스팅: 언제 쓰고 어디로 쏠지는 소유 클라, 맞았는지, 마무리까지 가는지, 언제 풀려나는지는 맞는 사람의 클라가 정한다 (client/KnoxVariants/scorpia_sting.lua).
---     끌려오고 날아가는 자리는 모든 클라가 같은 식(C.stingMoved, C.slashFlown, C.slashThrown)으로 옮긴다. bumped 상태의 원격 플레이어는 엔진이 위치를 맞춰 주지 않기 때문이다.
---   * 중거리 공격: 언제 쓰고 어디를 칠지는 소유 클라, 맞았는지는 맞는 사람의 클라가 정한다 (client/KnoxVariants/scorpia_mid.lua).
---   * 서버(server/KnoxScorpiaServer.lua)는 시작 알림을 다른 클라에 전하고, 반격·스팅·중거리 공격 피해를 넣는다. SP 는 피해만 같은 파일을 직접 부른다.
---
--- [클립] media/anims_X/Zombie/Zombie_KnoxScorpia_<이름>.x
---   Idle 6.0초 / Walk 1.0초 / StrideL·StrideR 1.5초 / BraceBack 1.9초 / BraceFront 1.8초 / BraceCounter 1.6초
---   StingWarn 1.95초 / StingPierceNear·Far 0.933초 / StingPullNear·Far 1.2초(0.9초에 되풀이) / StingRetrieveNear·Far 1.767초
---   StingSlashNear·Far 1.683초 (앞으로 0.3칸. 0.72초에 벤다) / StingRecoilNear·Far 2.2초 (뒤로 0.2칸)
---     Near·Far 는 몸은 같고 스파이크가 닿는 거리만 다르다(C.STING_NEAR 칸과 15칸). 노드가 C.VAR_REACH 만큼 섞는다 (m_2DBlends).
---     누운 사람용은 이름에 Low 가 붙는다(StingPullLowNear 등). 몸은 같고 스파이크 끝의 길만 낮다. 피어스는 둘이다: PierceMiss = 땅에 박힌 채, PierceLow = 들리는 가슴을 따라 올라온다. 노드가 C.VAR_REACH_Y 로 고른다.
---   LashNear·Far 2.55초 / SlamNear·Far 3.183초. 제자리. 1.05초(C.MID_AIM_MS)까지 표적을 따라보고 1.33초에 닿는다. 클립의 스파이크는 1.12초에 풀려 나간다. Near·Far 는 C.MID_NEAR 칸과 C.MID_MAX 칸
---   찔린 사람: media/anims_X/Bob/Bob_KnoxScorpia_StingHit 0.4초 / StingDragged 1.2초(0.9초에 되풀이) / StingLaunch 0.8초 (0.72초에 베인다) / StingFall 1.067초.
---     누운 사람: StingHitLow 0.4초 (엎드려 있었으면 StingHitRoll) / StingDraggedLow 1.2초 / StingLaunchLow 0.8초 / StingFreeLow 1.3초 (풀려나 도로 눕는다). 마무리에 맞은 뒤는 같은 StingFall.
---     이동은 클립에 없고 코드가 한다 (떠 있는 높이만 클립에 있다)
---   Crawl 0.7초 / CrawlIdle / CrawlTurnL·R / CrawlLungeStart·Success·Fail
---   엔진은 뼈 크기 키를 적용하지 않는다(AnimationPlayer 가 위치·회전만 섞는다). 그래서 셰이더에 보내는 신호는 빈 뼈의 높이로 넣었다:
---     Bip01_Prop1 높이 2 -> 10 : 스파이크를 Bip01_BackPack 자리로 직접 조종하는 세기 0 -> 1 (평소 0 이면 서 있는 모양으로 흔들린다)
---     Bip01_Prop1 높이 10 -> 18 : 조종 중인 스파이크의 고리를 등 뒤로 빼는 정도 0 -> 1 (마무리의 챔질)
---     Bip01_Prop1 옆 자리 1 -> 8 : 조종 중인 줄이 팽팽한 정도 0 -> 1 (1 이면 등 위에서 날까지 곧은 줄)
---     Bip01_Prop1 앞뒤 자리 1 -> 8 : 조종 중인 줄이 몸을 감은 정도 0 -> 1 (등에서 오른발까지 한 바퀴. Lash 만)
---     Bip01_Prop2 높이 2 -> 10 : 턱을 다무는 정도 0 -> 1 (평소 20도 벌림)
---   바닐라 클립에서 두 뼈는 높이 1 아래라 신호가 0 이다.
---   셰이더: knox_scorpiaspike.vert(스파이크), knox_scorpiabody.vert(턱·뼈날), aim_outline_solid.vert(조준 윤곽선. 퐁듀 모드의 같은 파일과 내용이 같아야 한다)
---
--- [노드] AnimSets/zombie/<상태>/KnoxScorpia_<이름>.xml. 스트라이드·버티기의 조건은 C.VAR_ANIM(STRING) == 클립 이름,
---   재생 위치는 C.progressVar(클립) 에 0~1 로 넣는다 (m_TrackTimeToVariable). 나머지는 C.VAR_KIND(BOOL) 조건이다.

require "KnoxVariantId"

KnoxScorpia = KnoxScorpia or {}
local C = KnoxScorpia

C.NET  = "KnoxScorpia"
C.KIND = "scorpia"

C.VAR_KIND = "KVScorpia"         -- BOOL. 걷기·서기·기어가기 노드의 조건
C.VAR_ANIM = "KnoxScorpiaAnim"   -- STRING. "" 또는 C.CLIP_MS 의 클립 이름
C.VAR_REACH = "KnoxScorpiaReach" -- FLOAT. 스팅과 중거리 공격 클립의 Near(0) 와 Far(1) 를 섞는 비율
C.VAR_REACH_Y = "KnoxScorpiaReachY" -- FLOAT. 스팅 클립을 고른다: 0 = 선 사람, 1 = 누운 사람, 2 = 누운 사람을 찔렀다 (피어스만). 중거리 공격은 늘 0
C.VAR_CAUGHT = "KnoxStingAnim"   -- STRING (플레이어). 스파이크에 찔려 쓰러질 때까지 "Hit" / "Dragged" / "Launch" / "Fall" (누운 사람은 "HitLow" / "HitRoll" / "DraggedLow" / "LaunchLow" / "FreeLow"), 중거리 공격에 맞으면 "Knock", 평소 ""

-- 클립 길이 (ms)
C.CLIP_MS = {
    StrideL    = 1500,
    StrideR    = 1500,
    BraceBack  = 1900,
    BraceFront = 1800,
    BraceCounter = 1600,
    StingWarn     = 1950,
    StingPierce   = 933,
    StingPull     = 900,    -- 당김 한 번. 클립은 1.2초
    StingRetrieve = 1767,
    StingSlash    = 1683,
    StingRecoil   = 2200,
    Lash = 2550,
    Slam = 3183,
}

-- 스트라이드
C.STRIDE_TILES       = 8      -- 클립이 나아가는 거리 (칸)
C.STRIDE_COOLDOWN_MS = 6000   -- 끝난 뒤부터
C.STRIDE_MIN_GOAL    = 9      -- 목표가 이 칸 안이면 걷는다 (임시값)
C.STRIDE_CLEAR       = 8.5    -- 앞으로 이만큼 트여 있어야 한다 (칸, 임시값)
C.STRIDE_HALF_WIDTH  = 0.3    -- 앞길을 볼 때 몸 중심에서 양옆으로 (칸, 임시값)
C.STRIDE_FACE_DOT    = 0.5    -- 목표 쪽을 이만큼은 보고 있어야 한다 (cos 60도, 임시값)
C.STRIDE_CHECK_MS    = 300    -- 판단 간격

-- 반격
C.COUNTER_FRONT_DOT  = 0.5    -- 민 사람이 정면 60도 안에 있어야 한다 (임시값)
C.COUNTER_HIT_MS     = 560    -- 뼈날을 다 뻗는 때. 날 끝은 몸 앞 약 1.2칸, 목 높이
C.COUNTER_REACH      = 1.5    -- 찌르는 방향으로 닿는 거리 (칸). 날 끝 1.2 + 맞는 사람 몸 반지름 0.3 (임시값)
C.COUNTER_HALF_WIDTH = 0.5    -- 찌르는 선에서 양옆으로 (칸, 임시값)
C.COUNTER_HEALTH     = 7      -- 전체 체력(100)에서 깎는 양 (12-30 사용자: 한 번 걸리면 빈사라 네 공격 다 절반쯤으로. 전에는 15). 상처의 출혈은 따로 들어간다
C.COUNTER_DEEP       = 10     -- % 깊은 상처. 나머지는 찢어진 상처
C.COUNTER_PARTS      = { "Torso_Upper", "Torso_Lower", "UpperArm_L", "UpperArm_R" }   -- 이 중 무작위 한 곳

-- 중거리 공격
C.MID_CLIPS       = { "Lash", "Slam" }   -- 이 중 무작위 하나
C.MID_MIN         = 0.72   -- 표적이 이보다 가까우면 바닐라 물기에 맡긴다 (칸). 바닐라가 물기를 시작하는 거리
C.MID_MAX         = 5      -- 닿는 거리 (칸)
C.MID_NEAR        = 1      -- Near 클립이 닿는 거리 (칸)
-- 12-30 인게임: 0.72초에 고정하고 반지름 0.6칸일 때는 걷기(실측 초당 약 1.95칸, 0.61초에 1.2칸)만으로 다 피했다.
-- 지금 값: 고정 뒤 0.28초. 걷기 0.55칸 -> 맞음, 달리기(실측 초당 약 3.8칸) 1.06칸 -> 피함
C.MID_AIM_MS      = 1050   -- 이때 표적이 서 있던 자리로 고정한다
C.MID_HIT_MS      = 1330   -- 맞는 때
C.MID_RADIUS      = 0.7    -- 친 자리에서 이 안에 있으면 맞는다 (칸, 임시값)
C.MID_COOLDOWN_MS = 2000   -- 끝난 뒤부터 (12-30 사용자. 전에는 5000)
C.MID_CHECK_MS    = 300    -- 판단 간격
C.MID_THROW       = 2      -- 맞고 뒤로 밀려나는 거리 (칸)
C.MID_THROW_TO    = 3.2    -- 가까이서 맞아도 스콜피아에게서 이만큼은 떨어지게 민다 (칸). 스팅으로 이을 수 있는 거리(C.STING_MIN)보다 조금 멀리
C.MID_HEALTH      = 5      -- 전체 체력(100)에서 깎는 양 (전에는 10)
C.MID_SCRATCH     = 66     -- % 긁힘. 나머지는 찢어진 상처 (바닐라 좀비 한 마리가 정면에서 할퀼 때와 같은 비율)
C.MID_PARTS       = C.COUNTER_PARTS   -- 이 중 무작위 한 곳

-- 스팅
C.STING_MAX          = 15     -- 닿는 거리 (칸)
C.STING_MIN          = 3      -- 표적이 이보다 가까우면 안 쓴다 (칸). 돌리는 동안 더 다가온 사람은 맞을 수 있다
                              -- 12-30 사용자: 5 -> 3. 마무리까지 가는 구간이 5~7칸뿐이었다. 3칸은 올려베기 클립이 줄어들 수 있는 한계(C.slashHitMs)
                              -- C.MID_MAX 칸 안에서는 중거리 공격을 쓸 수 없을 때(쿨타임)만 스팅을 쓴다
C.STING_COOLDOWN_MS  = 10000  -- 다 거둔 뒤부터 (임시값)
C.STING_CHECK_MS     = 300    -- 판단 간격
C.STING_AIM_MS       = 330    -- 피어스 시작부터 이때까지 표적을 따라보고, 이때 서 있던 자리로 고정한다. 클립에서 스파이크를 놓는 때(0.333초)
C.STING_HIT_MS       = 533    -- 피어스 시작부터 맞는 때까지
C.STING_RADIUS       = 0.6    -- 겨눈 자리에서 이 안에 있으면 맞는다 (칸, 임시값)
C.STING_DRAG         = 5      -- 맞으면 이만큼 끌고 오려 한다 (칸). 12-30 사용자: 맞은 거리와 상관없이 같게 (전에는 7칸 바로 밖에서 맞으면 1칸 끌리고 풀렸다)
C.STING_YANK         = 5      -- 마무리(챔질)는 스콜피아 앞 이만큼에 들어온 순간 시작한다 (칸)
C.STING_MELEE        = C.STING_YANK + C.STING_DRAG   -- 맞은 거리가 이 안이면 끌려오다 챔질 칸에 닿아 마무리까지 이어진다 (칸). 전에는 7로 따로 정했다
C.STING_CLOSE        = 6      -- 길이 막혀 마무리까지 못 가는 사람은 스콜피아 앞 이만큼까지만 끌려온다 (칸). C.STING_YANK 보다 커야 한다
C.STING_PULL_TILES   = 2.5    -- 당김 한 번(C.CLIP_MS.StingPull)에 끌려오는 거리 (칸)
C.STING_TURN_MS      = 150    -- 맞은 사람이 스콜피아 쪽으로 돌아가는 시간
C.STING_SCREAM       = "PainFromBite"   -- 꽂히는 순간의 비명 (바닐라 목소리 Voice<Male|Female>... 뒤에 붙는 이름). 물렸을 때 비명, 약 1초. DeathEaten 은 약 4초라 과했고 PainFromFallHigh 는 약했다 (12-31 사용자)
C.LOW_UP_MS          = 1250   -- 일어나기 시작한 지 이만큼까지는 누운 사람으로 친다. 바닐라 일어나기 1.88초 중 가슴이 아직 바닥 가까이에 있는 때까지 (빨리 일어나는 경우는 scorpia_sting.lua 의 lowUpMs)
C.LOW_CHEST          = 0.28   -- 누워서 찔리는 클립의 첫 자세에서 가슴이 플레이어 좌표보다 뒤에 있는 거리 (칸)
C.STING_HEALTH       = 12     -- 전체 체력(100)에서 깎는 양 (전에는 25)
C.STING_DEEP         = 30     -- % 깊은 상처. 나머지는 찢어진 상처
C.STING_PARTS        = { "Torso_Upper", "Torso_Lower", "UpperArm_L", "UpperArm_R", "ForeArm_L", "ForeArm_R", "Hand_L", "Hand_R" }   -- 이 중 무작위 한 곳. 머리와 목을 뺀 상체 전부 (12-30 사용자. 전에는 가슴만)
C.STING_NEAR         = { StingPierce = 2, StingPull = 1.15, StingRetrieve = 1.15, StingSlash = 1.15, StingRecoil = 1.15 }   -- Near 클립이 닿는 거리 (칸). Far 는 전부 C.STING_MAX

-- 콤보: 중거리 공격 -> 스팅
C.COMBO_CUT_MS       = 600    -- 중거리 공격을 맞히고 이만큼 지나면 남은 동작을 끊고 스팅으로 잇는다 (쓸 수 있을 때만)
C.COMBO_MS           = 2500   -- 중거리 공격 동작이 끝나고 이 안에 맞은 사람에게 스팅을 쓰면 콤보다
C.COMBO_SKIP_MS      = 1000   -- 지금은 안 쓴다 (워닝을 1.95초로 통일). 서버가 받는 skip 값의 한도로만 남아 있다. 전에는 콤보일 때 건너뛰던 워닝 앞부분. 1.95초 중 뒤쪽 0.95초(두 번째로 채는 동작)는 꼭 튼다

-- 스팅 마무리 (시각은 마무리 시작부터. 클립 StingSlash·StingLaunch 와 맞물려 있어 따로 바꾸면 어긋난다)
C.SLASH_OUT_MS       = 220    -- 스파이크가 뽑히며 몸이 뜨는 때
C.SLASH_FLY_MS       = 500    -- 뽑힌 뒤 맞을 때까지 날아오는 시간. C.STING_YANK 칸에서 시작했을 때
C.SLASH_FLY_MIN_MS   = 300    -- 3칸 안에서 시작했을 때. 그 사이는 거리만큼 섞는다
C.SLASH_DIST         = 1.15   -- 맞는 자리: 스콜피아 앞 (칸)
C.SLASH_THROW        = 1.15   -- 맞고 뒤로 날아가는 거리 (칸). 1.15 + 1.15 - 스콜피아가 나아간 0.3 = 2칸 떨어진 자리 (12-30 사용자. 전에는 4.15 = 5칸)
C.SLASH_THROW_MS     = 615    -- 날아가는 시간. 이때 땅에 닿는다
C.SLASH_HEALTH       = 10     -- 전체 체력(100)에서 깎는 양 (전에는 20)
C.SLASH_DEEP         = 30     -- % 깊은 상처. 나머지는 찢어진 상처
C.SLASH_PARTS        = C.STING_PARTS   -- 이 중 무작위 한 곳

-- 차에 부딪힌 속도 (m/s). 바닐라는 5부터 넘어질 수 있고 9.8 부터 무조건 넘어진다 (임시값: 10 = 약 36km/h)
C.CAR_FALL_SPEED  = 10
C.CAR_FORCE_SCALE = 0.15      -- 엔진이 hitForce 에 넣는 배율 (IsoGameCharacter.onHitByVehicle)

function C.progressVar(clip)
    return "KnoxScorpia" .. clip .. "T"
end

function C.isStride(clip)
    return clip == "StrideL" or clip == "StrideR"
end

--- 스팅에 찔려 끌려오거나 마무리에 맞아 날아가는 플레이어인지. 다른 특좀은 이때 넘어뜨리거나 날리지 않는다 (피해는 각자 그대로 넣는다)
function C.isCaught(p)
    return p:getVariableString(C.VAR_CAUGHT) ~= ""
end

function C.isSting(clip)
    return string.sub(clip, 1, 5) == "Sting"
end

function C.isMid(clip)
    return clip == "Lash" or clip == "Slam"
end

--- 끌기 시작 뒤 ms 동안 끌려온 거리 (칸). 당길 때마다 확 끌려왔다가 천천히 온다
function C.stingMoved(ms)
    if ms <= 0 then return 0 end
    local x = ms / C.CLIP_MS.StingPull
    local n = math.floor(x)
    local f = x - n
    local u = math.max(0, math.min(1, (f - 0.08) / 0.62))
    return C.STING_PULL_TILES * (n + 0.30 * f + 0.70 * u * u * (3 - 2 * u))
end

--- dist 칸을 끌려오는 데 걸리는 시간 (ms)
function C.stingPullMs(dist)
    if dist <= 0 then return 0 end
    local a, b = 0, C.CLIP_MS.StingPull * (dist / C.STING_PULL_TILES + 1)
    for _ = 1, 24 do
        local m = (a + b) / 2
        if C.stingMoved(m) < dist then a = m else b = m end
    end
    return b
end

--- dist 칸 앞에서 마무리를 시작했을 때 뼈날에 맞는 때 (ms). 가까우면 덜 날아오므로 빨리 맞는다
function C.slashHitMs(dist)
    local k = math.max(0, math.min(1, (dist - 3) / (C.STING_YANK - 3)))
    return C.SLASH_OUT_MS + C.SLASH_FLY_MIN_MS + (C.SLASH_FLY_MS - C.SLASH_FLY_MIN_MS) * k
end

--- 마무리 시작 뒤 ms 에, 시작한 자리에서 맞는 자리까지 가는 길의 몇 할을 왔는지 (0~1). hit = C.slashHitMs
-- 뽑힐 때까지 확 빨라지고, 뽑힌 뒤에는 평균의 1.21배로 시작해 갈수록 느려진다. 지수는 이어지는 자리에서 속도가 같아지는 값이다
function C.slashFlown(ms, hit)
    if ms >= hit then return 1 end
    local out, fly = C.SLASH_OUT_MS, hit - C.SLASH_OUT_MS
    if ms < out then return 0.109 * (math.max(0, ms) / out) ^ (0.891 * 1.21 * out / (0.109 * fly)) end
    local x = (ms - out) / fly
    return 0.109 + 0.891 * (1.21 * x - 0.21 * x * x)
end

--- 마무리 시작 뒤 ms 에 틀 StingSlash 클립의 시각 (ms). 클립은 C.STING_YANK 칸에서 시작한 것이라, 가까우면 기다리는 토막(뽑힌 뒤 440ms)만 빨리 돌린다
function C.slashClipMs(ms, hit)
    local out, wait = C.SLASH_OUT_MS, 440
    local cut = out + C.SLASH_FLY_MS - hit
    if ms < out then return ms end
    if ms < out + wait - cut then return out + (ms - out) * wait / (wait - cut) end
    return ms + cut
end

--- 마무리에 맞은 뒤 ms 동안 뒤로 날아간 거리 (칸)
function C.slashThrown(ms)
    return C.SLASH_THROW * (1 - (1 - math.max(0, math.min(1, ms / C.SLASH_THROW_MS))) ^ 1.6)
end

--- 스파이크가 dist 칸 앞에 닿게 하는 C.VAR_REACH 값
function C.stingReach(clip, dist)
    local near = C.STING_NEAR[clip]
    return math.max(0, math.min(1, (dist - near) / (C.STING_MAX - near)))
end

--- 중거리 공격이 dist 칸 앞에 닿게 하는 C.VAR_REACH 값
function C.midReach(dist)
    return math.max(0, math.min(1, (dist - C.MID_NEAR) / (C.MID_MAX - C.MID_NEAR)))
end

function C.isScorpia(z)
    return z ~= nil and KnoxVariantId.kindOf(z) == C.KIND
end

-- 클라 -> 서버: Stab { zid }  반격에 맞았다 (맞은 본인). SP 는 좀비 onlineID 가 전부 -1 이라 객체를 같이 넘긴다
function C.sendStab(player, z)
    if isClient() then
        sendClientCommand(player, C.NET, "Stab", { zid = z:getOnlineID() })
    else
        C.onStab(player, z:getOnlineID(), z)
    end
end

-- 클라 -> 서버: Wall { zid, dx, dy }  두드리기 대신 쓴 내려찍기가 닿았다 (소유 클라). 서버가 보는 쪽 맨 앞 장애물 하나를 부순다. SP 는 객체를 같이 넘긴다
function C.sendWall(player, z, dx, dy)
    if isClient() then
        sendClientCommand(player, C.NET, "Wall", { zid = z:getOnlineID(), dx = dx, dy = dy })
    else
        C.onWall(player, z:getOnlineID(), dx, dy, z)
    end
end

-- 스팅 알림. 클라 -> 서버: StingWarn { zid, skip } (skip = 콤보일 때 건너뛰는 워닝 앞부분 ms) / StingPierce { zid, dx, dy, d, low } (소유 클라. 쏘기 시작한 방향) / StingAim { zid, dx, dy, d, low } (소유 클라. 고정한 자리. low = 누운 사람을 노린다), StingHit { zid, x, y, dx, dy, d, cap, fin, low, roll } (fin = 마무리까지 간다, roll = 엎드려 있었다) / StingSlash { zid } (마무리에 맞았다) /
-- StingFree { zid, ms, why } (맞은 본인. why = "shove" 면 밀치고 벗어났다),
-- StingGlass { zid, x, y, z, north } (소유 클라. 스파이크가 깬 창문이 있는 칸과 면. 서버가 깨고 다른 클라에는 바닐라 패킷이 전한다),
-- StingDrop { zid, why } (끊긴 것을 본 소유 클라). 서버는 같은 이름으로 모든 클라에 전한다 (StingHit 은 StingDrag 로 바뀌고 pid 가 붙는다. StingSlash 는 전하지 않는다). SP 는 서버 파일을 직접 부른다
-- 중거리 공격도 같은 길로 보낸다: MidAim { zid, clip, dx, dy, d } (칠 자리를 정한 소유 클라), MidHit { zid, clip, x, y, dx, dy, dist } (맞은 본인. 맞은 자리와 밀려나는 방향·거리. 전할 때는 pid 가 붙는다)
function C.sendSting(player, step, args)
    if isClient() then
        sendClientCommand(player, C.NET, step, args)
    else
        C.onSting(player, step, args)
    end
end

-- ── 앞길 ────────────────────────────────────────────────────────────────────
-- 칸 하나에 발을 들일 수 있는지
local function squareOpen(sq)
    if not sq then return false, "not loaded" end
    if sq:isSolid() or sq:isSolidTrans() then return false, "solid" end
    if not sq:TreatAsSolidFloor() then return false, "no floor" end
    if sq:isWaterSquare() then return false, "water" end
    if sq:HasStairs() then return false, "stairs" end
    if sq:HasTree() then return false, "tree" end
    if sq:isVehicleIntersecting() then return false, "vehicle" end
    return true, nil
end

-- 칸 경계 한 면: 벽·닫힌 문·창문·넘는 담장이면 막힘
local function edgeOpen(a, b)
    local ok, why = squareOpen(b)
    if not ok then return false, why end
    if a:isBlockedTo(b) then return false, "wall" end
    if a:isWindowTo(b) then return false, "window" end
    if a:getHoppableTo(b) or a:getHoppableThumpableTo(b) then return false, "fence" end
    return true, nil
end

-- (x0, y0) 에서 (dx, dy) 방향으로 dist 칸이 트였는지. 대각선으로 칸을 넘을 때는 양쪽 갈래가 다 트여 있어야 한다
local function lineOpen(x0, y0, fz, dx, dy, dist)
    local cell = getCell()
    local px, py = math.floor(x0), math.floor(y0)
    local a = cell:getGridSquare(px, py, fz)
    if not a then return false, "not loaded" end
    local n = math.ceil(dist / 0.25)
    for i = 1, n do
        local d = dist * i / n
        local qx, qy = math.floor(x0 + dx * d), math.floor(y0 + dy * d)
        if qx ~= px or qy ~= py then
            local b = cell:getGridSquare(qx, qy, fz)
            if qx ~= px and qy ~= py then
                local m1, m2 = cell:getGridSquare(qx, py, fz), cell:getGridSquare(px, qy, fz)
                local ok, why = edgeOpen(a, m1)
                if ok then ok, why = edgeOpen(m1, b) end
                if ok then ok, why = edgeOpen(a, m2) end
                if ok then ok, why = edgeOpen(m2, b) end
                if not ok then return false, why, d end
            else
                local ok, why = edgeOpen(a, b)
                if not ok then return false, why, d end
            end
            a, px, py = b, qx, qy
        end
    end
    return true, nil
end

-- a 와 이웃한 b 사이가 총이나 창으로 건너편을 칠 수 있는 담장으로만 막혀 있는지 (12-31 사용자 결정: 스팅은 이런 담장을 지나간다)
--   바닐라 CombatManager.calculateHitListWeapon 이 보는 것과 같다: 시야가 트인 벽(transparentN/W)이면 건너편이 맞는다. 철망·철창살, 넘는 낮은 담장, 휜 철망이 여기 든다.
--   나무·철판·통나무 높은 담장은 시야가 막혀 있어 안 된다. 유리벽도 시야는 트였지만 담장이 아니라서 담장 표시가 있는 것만 받는다
local function fenceBetween(a, b)
    if a:isWindowBlockedTo(b) or a:isDoorBlockedTo(b) or a:isStairBlockedTo(b) then return false end
    local ax, ay, bx, by = a:getX(), a:getY(), b:getX(), b:getY()
    local sq = (bx > ax or by > ay) and b or a   -- 북쪽·서쪽 면의 담장은 그 칸에, 남쪽·동쪽 면의 담장은 이웃 칸에 있다
    if ay ~= by then
        return sq:has(IsoFlagType.transparentN)
            and (sq:has(IsoFlagType.SpearOnlyAttackThrough) or sq:has(IsoFlagType.HoppableN) or sq:has(IsoFlagType.TallHoppableN))
    end
    return sq:has(IsoFlagType.transparentW)
        and (sq:has(IsoFlagType.SpearOnlyAttackThrough) or sq:has(IsoFlagType.HoppableW) or sq:has(IsoFlagType.TallHoppableW))
end

-- sq 의 북쪽(north) 또는 서쪽 면에 있는 창문. 없으면 nil
local function windowOn(sq, north)
    local list = sq:getObjects()
    for i = 0, list:size() - 1 do
        local o = list:get(i)
        if instanceof(o, "IsoWindow") and o:isNorth() == north then return o end
    end
    return nil
end

-- sq 의 북쪽(north) 또는 서쪽 면이 창문이거나 창틀인지, 스파이크가 지나가는지 (12-31 사용자 결정)
--   열린 창, 깨진 창, 빈 창틀은 지나간다. 닫힌 유리창은 깨고 지나간다. 안 깨지는 창(makeWindowInvincible)에는 막힌다.
--   바리케이드는 바닐라 IsoBarricade.canAttackBypassIsoBarricade 의 총·창과 같다: 판자 1~2장과 쇠창살은 지나가고, 판자 3장부터와 철판은 막힌다.
--   커튼은 보지 않는다.
-- 반환: 창문이 아니면 nil. 창문이면 지나가는지, 깨야 할 창문(없으면 nil)
local function windowEdge(sq, opp, north)
    if not (north and (sq:has(IsoFlagType.WindowN) or sq:has(IsoFlagType.windowN))
        or not north and (sq:has(IsoFlagType.WindowW) or sq:has(IsoFlagType.windowW))) then return nil end
    local b1 = IsoBarricade.GetBarricadeOnSquare(sq, north and IsoDirections.N or IsoDirections.W)
    local b2 = IsoBarricade.GetBarricadeOnSquare(opp, north and IsoDirections.S or IsoDirections.E)
    if b1 and b1:isBlockVision() or b2 and b2:isBlockVision() then return false, nil end
    local win = windowOn(sq, north)
    if not win or win:isDestroyed() or win:IsOpen() then return true, nil end
    if win:isInvincible() then return false, nil end
    return true, win
end

--- (x, y, fz) 칸의 북쪽(north) 또는 서쪽 면에서 스팅이 깰 창문. 없으면 nil (서버가 깨기 전에 다시 본다)
function C.glassAt(x, y, fz, north)
    local cell = getCell()
    local sq = cell:getGridSquare(x, y, fz)
    if not sq then return nil end
    local _, win = windowEdge(sq, cell:getGridSquare(north and x or x - 1, north and y - 1 or y, fz), north)
    return win
end

-- 스파이크가 a 칸에서 이웃한 b 칸으로 지나가는지. 벽·담장·닫힌 문·닫힌 창문·막아 둔 창문에 막힌다 (isBlockedTo 는 낮은 담장도 벽으로 친다).
-- pierce = true 면 총이나 창으로 건너편을 칠 수 있는 담장과 창문은 지나간다. 반환: 지나가는지, 뚫은 것("fence" | "window" | nil), 깨야 할 창문
local function spikePasses(a, b, pierce)
    if not a or not b then return false end
    if pierce then
        local north = a:getY() ~= b:getY()
        local near = b:getX() > a:getX() or b:getY() > a:getY()   -- 면을 가진 칸이 b 쪽인지
        local ok, win = windowEdge(near and b or a, near and a or b, north)
        if ok ~= nil then
            if not ok or a:isWallTo(b) or a:isDoorBlockedTo(b) or a:isStairBlockedTo(b) then return false end
            return true, "window", win
        end
    end
    if not a:isBlockedTo(b) then return true end
    if pierce and fenceBetween(a, b) then return true, "fence" end
    return false
end

-- a -> m -> b 로 두 번 넘는다 (대각선). 반환: 지나가는지, 뚫은 것, 깨야 할 창문 둘
local function spikePassesVia(a, m, b, pierce)
    local ok, k1, w1 = spikePasses(a, m, pierce)
    if not ok then return false end
    local ok2, k2, w2 = spikePasses(m, b, pierce)
    if not ok2 then return false end
    return true, k1 or k2, w1, w2
end

--- (x0, y0) 에서 (dx, dy) 방향으로 쏜 스파이크가 나아가는 거리. 안 막히면 dist
-- pierce = true 면 담장과 창문을 뚫는다 (스팅만. 중거리 공격은 담장과 닫힌 창문에 막힌다).
-- 나머지 반환값: 처음 뚫은 담장이나 창문까지의 거리(없으면 nil), 그것이 "fence" 인지 "window" 인지, 지나가며 깨야 할 창문 목록
function C.spikeReach(x0, y0, fz, dx, dy, dist, pierce)
    local cell = getCell()
    fz = math.floor(fz)
    local px, py = math.floor(x0), math.floor(y0)
    local a = cell:getGridSquare(px, py, fz)
    local d, stop, what, glass = 0, nil, nil, {}
    while d < dist do
        d = math.min(d + 0.1, dist)
        local qx, qy = math.floor(x0 + dx * d), math.floor(y0 + dy * d)
        if qx ~= px or qy ~= py then
            local b = cell:getGridSquare(qx, qy, fz)
            local ok, kind, w1, w2
            if qx ~= px and qy ~= py then
                local m1, m2 = cell:getGridSquare(qx, py, fz), cell:getGridSquare(px, qy, fz)
                ok, kind, w1, w2 = spikePassesVia(a, m1, b, pierce)
                if not ok or kind then   -- 담장이나 창문이 없는 쪽으로 돌아갈 수 있으면 그쪽으로 친다
                    local ok2, kind2, v1, v2 = spikePassesVia(a, m2, b, pierce)
                    if ok2 and (not ok or not kind2) then ok, kind, w1, w2 = true, kind2, v1, v2 end
                end
            else
                ok, kind, w1 = spikePasses(a, b, pierce)
            end
            if not ok then return math.max(0, d - 0.15), stop, what, glass end
            if kind and not stop then stop, what = d, kind end
            if w1 then glass[#glass + 1] = w1 end
            if w2 then glass[#glass + 1] = w2 end
            a, px, py = b, qx, qy
        end
    end
    return dist, stop, what, glass
end

--- 스트라이드 앞길 검사. 몸 너비만큼 벌린 두 줄을 본다. 반환: 트였으면 true, 막힌 이유, 막힌 거리
function C.strideClear(z, dx, dy)
    local x, y, fz = z:getX(), z:getY(), math.floor(z:getZ())
    local w = C.STRIDE_HALF_WIDTH
    for s = -1, 1, 2 do
        local ok, why, d = lineOpen(x - dy * w * s, y + dx * w * s, fz, dx, dy, C.STRIDE_CLEAR)
        if not ok then return false, why, d end
    end
    return true, nil
end

return C
