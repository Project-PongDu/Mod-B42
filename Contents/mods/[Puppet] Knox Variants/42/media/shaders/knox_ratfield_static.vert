#version 330

layout (location = 0) in vec4 vertex;
layout (location = 1) in vec4 normal;
layout (location = 2) in vec2 uv;

out vec3 vertColour;
out vec3 vertNormal;
out vec2 texCoords;

uniform mat4 ModelViewProjection;
uniform mat4 transform;
uniform float targetDepth = 0.5;
uniform float HighResDepthMultiplier = 0.0;
uniform float FinalScale = 1.0;
uniform vec3 TintColour;

// ---- 컬티스트 쥐 장판: 쥐 200마리가 든 정적 메시 하나를 이 셰이더가 움직인다 ----
// 정점 자료: vertex = 쥐 기준 달리기 자세 A(크기 반영), normal = 자세 B - 자세 A, uv.x 정수부 = 쥐 번호(0~199)
// TintColour = (-T, -S, 방향/pi).  T = 기도 반복(PrayLoop) 시작 뒤 초(릴리즈 → 장판), S = 랫스웜 시작 뒤 초(1 이면 랫스웜 아님)
// 길이 단위 1 = 1.5타일. 모델 좌표 (x, z) = 타일 (x, -y) / 1.5. 컬티스트 클립은 -z 를 보고, 오른손은 -x 쪽이다
const float RN = 200.0;
const float TAU = 6.2831853;
const float SPD = 1.95;      // 달리기 속도(쥐 크기 1 기준)
const float RUNV = 2.625;    // 리트리브 도움닫기 속도
const float FAR = 6.42;      // 돌진 거리: 손끝에서 6.42 = 컬티스트에서 10타일
const float FAN = 0.1489;    // 돌진 퍼짐 반각 8.53도: 10타일 끝에서 폭 3타일
const vec2 HAND = vec2(0.22, 0.078);   // 땅을 짚은 손끝: 앞, 오른쪽

float hsh(float i, float k) { float p = fract((i + 1.0) * 0.1031 + k * 0.7373); p *= p + 33.33; p *= p + p; return fract(p); }

// 릴리즈 뒤 ta 초의 자리(xz)와 진행 방향
void fieldPos(float i, float ta, out vec2 pos, out vec2 dir) {
	float s = 0.7 + 0.3 * hsh(i, 1.0);
	float rho = sqrt(0.2025 + (9.9225 - 0.2025) * (i + hsh(i, 2.0)) / RN);
	float v = SPD * s;
	float a0 = TAU * hsh(i, 6.0);
	float r0 = 0.07 + 0.22 * hsh(i, 7.0);
	float da = 0.5 + 0.6 * hsh(i, 8.0) + 0.35 * rho;
	float tq = min(length(vec2(rho - r0, (r0 + rho) * 0.5 * da)) / v, 2.6);
	if (ta < tq) {            // 바닥에 닿은 자리에서 나선으로 제 궤도까지
		float u = ta / tq;
		float rr = r0 + (rho - r0) * u;
		float an = a0 + da * u;
		vec2 e = vec2(cos(an), sin(an));
		pos = rr * e;
		dir = normalize((rho - r0) * e + rr * da * vec2(-e.y, e.x));
	} else {                  // 앤트밀: 전부 같은 방향으로 컬티스트 둘레를 돈다
		float th = a0 + da + (v / rho) * (ta - tq);
		float amp = (0.02 + 0.05 * hsh(i, 3.0)) * clamp(ta - tq, 0.0, 1.0);
		float rr = rho + amp * sin((2.0 + floor(3.0 * hsh(i, 4.0))) * th + TAU * hsh(i, 5.0));
		vec2 e = vec2(cos(th), sin(th));
		pos = rr * e;
		dir = vec2(-e.y, e.x);
	}
}

void main()
{
	float T = -TintColour.x;
	float S = -TintColour.y;
	float fa = TintColour.z * 3.14159265;
	vec2 F = vec2(cos(fa), sin(fa));     // 컬티스트가 보는 방향
	vec2 R = vec2(F.y, -F.x);               // 오른쪽

	float i = floor(uv.x + 0.0001);
	vec3 lp = vertex.xyz;
	vec3 ld = normal.xyz;

	float te = 0.255 + 1.7 * mod(i * 73.0, RN) / (RN - 1.0);   // 한 마리씩 같은 간격으로 풀린다
	float ta = T - te;
	vec2 pos = vec2(0.0);
	vec2 dir = vec2(1.0, 0.0);
	float y = 0.0;
	float sc = 1.0;
	float gait = T * 3.75 + hsh(i, 10.0);
	bool hide = ta < 0.0;

	if (!hide) {
		fieldPos(i, ta, pos, dir);
		if (S >= 0.0) {
			float rho = length(pos);
			float hit = 0.5 + 0.97 * i / (RN - 1.0);            // 가까운 쥐부터 차례로 회수
			float off = hit - 0.30;
			float lr = 0.40 + 0.13 * mod(i * 7.0, 5.0) / 4.0;
			float st = off - clamp((rho - lr) / RUNV, 0.18, off);
			float outT = 2.03 + 0.67 * mod(i * 29.0, RN) / (RN - 1.0);
			if (S >= st) {
				vec2 A; vec2 tg;
				fieldPos(i, ta - (S - st), A, tg);
				float r = max(length(A), 0.001);
				vec2 ux = A / r;
				vec2 C = ux * min(lr, max(r * 0.85, 0.25));
				if (S < off) {                 // 도움닫기: 몸을 틀며 점점 빨라진다
					float q = (S - st) / (off - st);
					float u = 0.45 * q + 0.55 * q * q;
					vec2 B = A + tg * min(r * 0.25, 0.22);
					pos = (1.0 - u) * (1.0 - u) * A + 2.0 * u * (1.0 - u) * B + u * u * C;
					dir = normalize(2.0 * (1.0 - u) * (B - A) + 2.0 * u * (C - B) + vec2(0.0001, 0.0));
					gait = u * distance(A, C) * 1.92 + hsh(i, 10.0);
				} else if (S < hit) {          // 도약: 포물선으로 코트 속까지
					float q = (S - off) / 0.30;
					float top = 0.36 + 0.33 * fract(i * 0.618);
					float arc = 0.10 + 0.05 * mod(i * 3.0, 4.0) / 3.0;
					pos = mix(C, ux * 0.035, q);
					y = top * q + 4.0 * arc * q * (1.0 - q);
					dir = -ux;
					sc = 1.0 - 0.75 * max(0.0, (q - 0.86) / 0.14);
					gait = 0.0;
				} else if (S < outT) {         // 코트 속 (팔을 타는 건 컬티스트 뼈에 붙인 모형이 맡는다)
					hide = true;
				} else {                       // 손끝에서 앞으로 부채꼴 돌진
					float x = S - outT;
					float D = x < 0.35 ? 2.25 * x + 2.55 * x * x / 0.7 : 2.25 * 0.35 + 2.55 * 0.175 + 4.8 * (x - 0.35);
					if (D > FAR) {
						hide = true;
					} else {
						float th = (fract(i * 0.754877) * 2.0 - 1.0) * FAN;
						float side = fract(i * 0.569840) * 2.0 - 1.0;
						float lat = side * 0.05 * min(1.0, D * 4.0) + sin(th) * D + 0.03 * (sin(D * 5.0 + i) - sin(i));
						pos = F * (HAND.x + 0.02 + cos(th) * D) + R * (HAND.y + lat);
						dir = normalize(F * cos(th) + R * (sin(th) + 0.15 * cos(D * 5.0 + i)));
						y = max(0.0, 0.012 * (1.0 - D * 8.0));
						sc = min(1.0, (FAR - D) / 0.4);
						gait = D * 1.01 + hsh(i, 10.0);
					}
				}
			}
		}
	}

	float k = 0.5 - 0.5 * cos(TAU * gait);
	vec3 p = (lp + ld * k) * sc;
	vec3 P = vec3(pos.x - p.x * dir.y - p.z * dir.x, y + p.y, pos.y + p.x * dir.x - p.z * dir.y);

	texCoords = vec2(uv.x - i, uv.y);
	vertNormal = vec3(0.0, 1.0, 0.0);
	vertColour = vec3(1.0, 1.0, 1.0);

	vec4 positionScaled = transform * vec4(P, 1.0);
	positionScaled.xyz *= FinalScale;
	vec4 o = ModelViewProjection * positionScaled;
	vec4 origin = ModelViewProjection * vec4(0.0, 0.0, 0.0, 1.0);
	o.z += (origin.z - o.z) * HighResDepthMultiplier;
	float clip = ((o.z + 1.0) / 2.0);
	clip += targetDepth - 0.5;
	o.z = (clip * 2.0) - 1.0;
	if (hide) { o = vec4(2.0, 2.0, 2.0, 1.0); }
	gl_Position = o;
}
