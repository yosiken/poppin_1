"""ポゴの跳躍を数値計算で再現し、進み続けられる速度を出す。

    python3 tools/sim_bounce.py

scripts/pogo_player.gd の _physics_process / _handle_bounce と、
resources/pogo_stats_default.tres の値をそのまま写してある。
平地で右を押しっぱなしにした場合の定常値を出す。

強制スクロール区間のスクロール速度を決めるために書いた
（docs/検討_強制スクロール区間.md 参照）。
パラメータを変えたらここの定数も合わせること。実機の値は
scenes/AutoplayDebug.tscn をヘッドレスで走らせると取れる。
"""
import math
D=1/60
G=450.0; TERM=1350.0; DRAG=0.04
REST=0.18; BADD=250.0; BAUTH=0.7; PAUTH=0.4; MAXB=1550.0
TILTSPD=30.0; TILTLIM=35.0
AC=20.0; ACMAX=400.0
CT=0.15; CHOLD=0.25; CMULT=1.7; CRESTM=1.45

def bounce(vx,vy,tilt,c):
    mult=1.0+(CMULT-1.0)*c; rm=1.0+(CRESTM-1.0)*c
    rvx,rvy = vx*REST*rm, -vy*REST*rm
    rl=math.hypot(rvx,rvy)
    tr=math.radians(tilt); dx,dy=math.sin(tr),-math.cos(tr)
    ox=rvx+(dx*rl-rvx)*PAUTH; oy=rvy+(dy*rl-rvy)*PAUTH
    kx,ky=dx*BAUTH, -1.0+(dy+1.0)*BAUTH
    kl=math.hypot(kx,ky); kx,ky=kx/kl,ky/kl
    ox+=kx*BADD*mult; oy+=ky*BADD*mult
    l=math.hypot(ox,oy)
    if l>MAXB: ox,oy=ox/l*MAXB,oy/l*MAXB
    return ox,oy

def run(use_charge, secs=20.0):
    x=y=vx=vy=0.0; tilt=0.0; charge=0.0
    pinned=False; hold=0.0; pv=(0.0,0.0)
    t=0.0; out=[]; peak=0.0
    while t<secs:
        tilt=min(TILTLIM, tilt+TILTSPD*D)
        if use_charge: charge=min(1.0, charge+D/CT)
        if pinned:
            hold-=D
            if hold<=0.0:
                vx,vy=bounce(pv[0],pv[1],tilt,charge); charge=0.0; pinned=False
                out.append((t,x,peak)); peak=0.0
            t+=D; continue
        vy=min(TERM, vy+G*D); vx+=(0.0-vx)*(DRAG*D)
        if not (vx>0 and vx>=ACMAX): vx+=AC*D
        y+=vy*D; x+=vx*D; peak=min(peak,y)
        if y>=0.0 and vy>0:
            y=0.0
            if use_charge:
                pinned=True; hold=CHOLD; pv=(vx,vy)
            else:
                vx,vy=bounce(vx,vy,tilt,0.0)
                out.append((t,x,peak)); peak=0.0
        t+=D
    return out

for label,ch in (("ためなし（右だけ）",False),("ため続ける（右＋Space）",True)):
    b=run(ch)
    seg=b[len(b)//2:]
    dt=(seg[-1][0]-seg[0][0])/(len(seg)-1)
    spd=(seg[-1][1]-seg[0][1])/(seg[-1][0]-seg[0][0])
    h=-min(p[2] for p in seg)
    print("%-24s 横速度 %6.1f px/秒 | 周期 %.2f 秒 | 高さ %5.1f px | 1回の飛距離 %5.1f px"
          % (label, spd, dt, h, spd*dt))
