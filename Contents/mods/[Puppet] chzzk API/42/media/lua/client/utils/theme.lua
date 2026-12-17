-- ═══════════════════════════════════════════════════════════════════════════
--  퐁듀 UI 테마 (공용 leaf 모듈)
--
--  샌드박스 PongDu.UI_Theme (서버 공통) 값으로 화면 모양만 바꾼다.
--   1 = 퐁듀 기본 테마 (기존 그리기 코드 그대로)
--   2 = 레트로퓨처 테마 (인광 녹색 화면 + 스캔라인 + 모서리 브래킷)
--  기능·배치·판정은 테마와 무관하다. featureId 색(utils/colorMap)과 위험도 구간 색은
--  테마가 덮지 않고, 바탕·테두리·장식·안내 글자색만 바꾼다.
--
--  텍스처를 쓰지 않고 drawRect 만으로 그린다(스텐실 없음, 슬롯 5칸에서도 가볍다).
--
--  ※ 이 파일은 의존성이 없어야 한다(require 금지). colorMap/textOutline 과 같은 이유.
-- ═══════════════════════════════════════════════════════════════════════════

local LOG = "[PongDu][Theme] "

local _a = {}

_a.DEFAULT = 1
_a.RETRO     = 2

-- 레트로퓨처 테마 팔레트 (0~1 RGB)
_a.P = {
    screen  = {0.010, 0.030, 0.021},   -- 화면 바탕
    well    = {0.006, 0.020, 0.014},   -- 움푹한 칸 (게이지 바 바탕)
    edge    = {0.17,  0.50,  0.34},    -- 테두리
    text    = {0.84,  0.95,  0.87},    -- 본문 글자
    muted   = {0.50,  0.66,  0.57},    -- 보조 글자
    accent  = {0.62,  0.97,  0.75},    -- 강조
    chassis = {0.118, 0.126, 0.104},   -- 기기 몸통
    rubber  = {0.036, 0.039, 0.035},   -- 기기 바깥 고무
}

-- 큐박스 슬롯: 화면 바탕 위에 얹는 featureId 색 농도. 높일수록 기본 테마에 가까워진다.
_a.SLOT_TINT = 0.35
-- 스캔라인: SCAN_STEP px 마다 1px 검정 줄
_a.SCAN_STEP = 3

-- 값은 쓸 때 읽는다(파일 로드 시점엔 SandboxVars 가 비어 있다). 바뀔 때만 로그.
local lastLogged = nil
function _a.current()
    local v = SandboxVars.PongDu.UI_Theme
    if v ~= lastLogged then
        print(LOG .. "UI_Theme=" .. tostring(v))
        lastLogged = v
    end
    return v
end

function _a.isRetro()
    return _a.current() == _a.RETRO
end

-- c 를 흰색 쪽으로 k 만큼 밝힌 r, g, b
function _a.lighten(c, k)
    return c[1] + (1 - c[1]) * k, c[2] + (1 - c[2]) * k, c[3] + (1 - c[3]) * k
end

function _a.scanlines(ui, x, y, w, h, alpha)
    local yy = y
    local bottom = y + h
    while yy < bottom do
        ui:drawRect(x, yy, w, 1, alpha, 0, 0, 0)
        yy = yy + _a.SCAN_STEP
    end
end

-- 네 모서리 ㄱ자 브래킷. len = 팔 길이, th = 두께.
function _a.brackets(ui, x, y, w, h, len, th, alpha, c)
    local r, g, b = c[1], c[2], c[3]
    local x2 = x + w
    local y2 = y + h
    ui:drawRect(x,        y,        len, th,  alpha, r, g, b)
    ui:drawRect(x,        y,        th,  len, alpha, r, g, b)
    ui:drawRect(x2 - len, y,        len, th,  alpha, r, g, b)
    ui:drawRect(x2 - th,  y,        th,  len, alpha, r, g, b)
    ui:drawRect(x,        y2 - th,  len, th,  alpha, r, g, b)
    ui:drawRect(x,        y2 - len, th,  len, alpha, r, g, b)
    ui:drawRect(x2 - len, y2 - th,  len, th,  alpha, r, g, b)
    ui:drawRect(x2 - th,  y2 - len, th,  len, alpha, r, g, b)
end

-- 기기 프레임 패널: 고무 -> 몸통 -> 화면 3겹 + 스캔라인 + 테두리 + 브래킷 + 우상단 LED.
-- c = 테두리·브래킷·LED 색. 화면은 사방 SHELL_INSET px 안쪽에서 시작한다.
_a.SHELL_INSET = 5
function _a.shell(ui, x, y, w, h, c)
    local P = _a.P
    local i = _a.SHELL_INSET
    ui:drawRect(x, y, w, h, 0.95, P.rubber[1], P.rubber[2], P.rubber[3])
    ui:drawRect(x + 2, y + 2, w - 4, h - 4, 0.95, P.chassis[1], P.chassis[2], P.chassis[3])
    local sx, sy, sw, sh = x + i, y + i, w - i * 2, h - i * 2
    ui:drawRect(sx, sy, sw, sh, 0.96, P.screen[1], P.screen[2], P.screen[3])
    _a.scanlines(ui, sx, sy, sw, sh, 0.22)
    ui:drawRectBorder(sx, sy, sw, sh, 0.45, c[1], c[2], c[3])
    _a.brackets(ui, sx + 2, sy + 2, sw - 4, sh - 4, 10, 2, 0.9, c)
    ui:drawRect(x + w - 16, y + 1, 8, 2, 0.9, c[1], c[2], c[3])
end

return _a
