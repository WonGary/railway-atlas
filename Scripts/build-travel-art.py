"""Draw the offline destination prints. Run from the project root with Pillow 11.3."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageColor
from math import sin,cos,pi
import random,json
out=Path("Sources/RailwayAtlas/Resources/TravelPrints")
out.mkdir(exist_ok=True)
# Map each destination explicitly. Do not infer a station's city from substrings.
domestic={
'北京':'temple pines','上海':'pearl spire','广州':'canton towers','深圳':'needle towers','南京':'wall pagoda',
'杭州':'lake pagoda','武汉':'hubei truss','成都':'panda bamboo','重庆':'cable towers','西安':'wall gate',
'郑州':'corn tower','长沙':'island bridge','南昌':'pavilion river','天津':'wheel bridge','青岛':'pier roofs',
'沈阳':'gate pines','哈尔滨':'onion snow','昆明':'gulls lake','乌鲁木齐':'minaret peak','拉萨':'palace peak',
'香港':'junk towers','澳门':'ruin tower','台北':'taipei peak','高雄':'pier tower'}
world={
'阿拉木图':'cathedral peak','阿斯塔纳':'bayterek dome','塔什干':'registan minaret','比什凯克':'arch peak',
'柏林':'brandenburg tv','伦敦':'westminster wheel','巴黎':'eiffel roofs','纽约':'liberty empire',
'东京':'redtower fuji','京都':'pagoda torii','大阪':'castle tower','首尔':'tv gate','新加坡':'marina trees',
'悉尼':'opera bridge','孟买':'gateway dome','米兰':'duomo tower','马德里':'metropolis roofs','巴塞罗那':'sagrada spire',
'莫斯科':'basil spire','斯德哥尔摩':'townhall roofs','蒙得维的亚':'salvo river','丹尼丁':'station clock',
'旧金山':'golden hills','芝加哥':'willis towers','洛杉矶':'palm hills','华盛顿':'capitol needle','西雅图':'space peak',
'开罗':'pyramid palm','迪拜':'khalifa towers','吉隆坡':'petronas towers','曼谷':'wat spire','伊斯坦布尔':'mosque minaret',
'罗马':'colosseum dome','威尼斯':'campanile dome','阿姆斯特丹':'canal mill','鹿特丹':'erasmus towers','布拉格':'charles spire',
'慕尼黑':'twin roofs','汉堡':'philharmonic cranes','法兰克福':'bank towers','科隆':'gothic bridge','维也纳':'stephen roofs',
'哥本哈根':'nyhavn spire','里斯本':'tram roofs','雅典':'parthenon hills','多伦多':'cn towers','温哥华':'sails peak',
'里约热内卢':'corcovado bay','布宜诺斯艾利斯':'obelisk roofs','墨尔本':'flinders spire','奥克兰':'skytower bay',
'新德里':'india dome','圣彼得堡':'admiralty river','开普敦':'table bay','苏黎世':'minster peak'}
countries={
'中国':'greatwall hills','德国':'rhine castle','日本':'torii fuji','法国':'chateau roofs','英国':'viaduct hills',
'美国':'mesa desert','印度':'taj minaret','澳大利亚':'outback desert','意大利':'pisa roofs','西班牙':'aqueduct hills',
'荷兰':'windmill canal','加拿大':'maple peak','瑞典':'cabins snow','新加坡':'marina trees','俄罗斯':'kremlin snow',
'瑞士':'alpine peak','乌拉圭':'lighthouse bay','新西兰':'fern peak','哈萨克斯坦':'yurt steppe'}
stations={
'东京站':'东京','京都站':'京都','北京南站':'北京','上海虹桥站':'上海','伦敦圣潘克拉斯':'伦敦','巴黎北站':'巴黎',
'柏林中央站':'柏林','柏林中央车站':'柏林','纽约中央车站':'纽约','孟买贾特拉帕蒂站':'孟买','悉尼中央站':'悉尼',
'米兰中央站':'米兰','马德里阿托查':'马德里','沙特莱地铁站':'巴黎','贝克街地铁站':'伦敦','威斯敏斯特地铁站':'伦敦',
'国王花园地铁站':'斯德哥尔摩','美丽岛站':'高雄','金钟站':'香港','人民广场站':'上海','乌节站':'新加坡','阿尔巴特地铁站':'莫斯科',
'索尔地铁站':'马德里','阿蒂加斯历史车站':'蒙得维的亚','丹尼丁站':'丹尼丁','阿拉木图二站':'阿拉木图','阿拉木图一站':'阿拉木图'}
# Sky, distance, light facade, side facade, deep shadow, highlights.
palettes=[p.split() for p in [
'092e46 28738a f6c86a c87347 081f34 ffeab9','173046 457884 a7e3da 399695 0a263a ffe2a2',
'442546 965571 ffae75 d76451 291c39 ffe09b','133a3f 3a847d f5c874 b66e3a 07282d fff4c9',
'1c244f 495b91 fcc684 c47b58 16193c bbe1ee','502235 985054 f4c78c b8553d 311b30 ffebb7',
'19364d 386d92 f8ede0 b8bfd1 0b2540 ffac5f','11274b 305881 71d2c1 258b98 101937 ffd47d']]
def paint(key,recipe,pal):
    rng=random.Random(key)
    top,far,lit,shade,ink,glow=['#'+v for v in palettes[pal]]
    S=4
    im=Image.new('RGB',(320*S,150*S),top);d=ImageDraw.Draw(im)
    def line(points,c,w=1):
        d.line([(round(x*S),round((150-y)*S)) for x,y in points],fill=c,width=round(w*S),joint='curve')
    def poly(points,c):
        d.polygon([(round(x*S),round((150-y)*S))for x,y in points],fill=c)
    def box(x,y,w,h,c):
        poly([(x,y),(x+w,y),(x+w,y+h),(x,y+h)],c)
    def oval(x,y,r,c,ry=None):
        b=ry or r
        d.ellipse(((x-r)*S,(150-y-b)*S,(x+r)*S,(150-y+b)*S),fill=c)
    def mix(a,b,t):
        return tuple(round(x+(y-x)*t)for x,y in zip(ImageColor.getrgb(a),ImageColor.getrgb(b)))
    def arch(x,y,w,h,c):
        box(x-w/2,y,w,h-w/2,c);oval(x,y+h-w/2,w/2,c)
    def block(x,y,w,h,c=lit,windows=True):
        box(x,y,w,h,c);box(x+w*.69,y,w*.31,h,shade)
        if windows:
            for i in range(3,int(w*.65),6):
                for j in range(3,int(h-2),8):box(x+i,y+j,2.6,4,ink)
    def peak(x,y,w,h,c):
        poly([(x-w/2,y),(x,y+h),(x+w/2,y)],c)
    def roof(x,y,w,h,c):
        poly([(x-w/2,y+3),(x-w*.29,y+h*.42),(x,y+h),(x+w*.29,y+h*.42),(x+w/2,y+3),(x+w*.42,y),(x-w*.42,y)],c)
    def spire(x,y,h,w=14):
        block(x-w/2,y,w,h*.71);peak(x,y+h*.71,w+3,h*.29,glow)
        box(x-w*.64,y+h*.68,w*1.28,2,ink)
    def dome(x,y,r,c):
        oval(x,y,r,c);box(x-r,y-r,2*r,r,shade);box(x-r-2,y,2*r+4,3,glow)
        line([(x,y+r),(x,y+r+9)],glow,2);oval(x,y+r+6,2,glow)
        for k in [-.64,-.34,.34,.64]:
            line([(x+k*r*cos(a/12*pi/2),y+r*sin(a/12*pi/2))for a in range(13)],ink,1)
    def bridge(a,b,y,h,c):
        for x in [a,b]:
            box(x-3,y-10,6,h+10,c);box(x-5,y+h-3,10,3,c)
        def cable(t):return y+6+(h-9)*(2*t-1)**2
        for i in range(13):
            x=a+(b-a)*i/12
            line([(x,y),(x,cable(i/12))],c)
        line([(a+(b-a)*i/40,cable(i/40))for i in range(41)],c,2)
        line([(a-38,y),(a,y+h-3),(b,y+h-3),(b+40,y)],c,1)
        box(a-42,y-4,b-a+84,5,c)
    def pine(x,y,h,c):
        for i in range(3):peak(x,y+h*i*.23,h*(.67-.1*i),h*.55,c)
        box(x-1,y-3,2,h,c)
    a,b=recipe.split()
    for i in range(150*S):
        d.line((0,i,320*S,i),fill=mix(top,far,min(1,(i/(150*S))**1.3)))
    for i in range(23):
        x=rng.randrange(310);y=rng.randrange(67,143)
        if i%7==0:line([(x-2,y),(x+2,y)],glow);line([(x,y-2),(x,y+2)],glow)
        else:oval(x,y,.65,glow)
    for i in range(5):
        x=rng.randrange(240);y=rng.randrange(60,103)
        box(x,y,rng.randrange(23,68),1.6,mix(top,far,.55))
    if b in ('peak','fuji','snow','hills','steppe','desert') or a in ['alpine','greatwall','table']:
        for x in range(-24,370,62):
            h=rng.randint(41,87)
            if b=='fuji':x=220;h=100
            poly([(x-93,26),(x-37,h*.78),(x-6,h+22),(x+10,h+22),(x+86,26)],far)
            poly([(x-6,h+21),(x+10,h+21),(x+86,26),(x+40,34)],mix(far,ink,.38))
            if b in ('peak','fuji','snow'):
                poly([(x-31,h-6),(x-6,h+22),(x+10,h+22),(x+32,h-6),(x+9,h+5),(x+1,h-7),(x-6,h+9)],glow)
            if b=='fuji':break
    for x in range(-3,320,11):
        y=rng.randrange(19,56)
        box(x,15,11,y-15,mix(far,ink,.42))
        if b=='roofs':peak(x+5,y,11,12,ink)
        if x%3==0:box(x+2,y-9,2,4,glow)
    if b=='bridge':bridge(42,141,38,46,shade)
    if b=='spire':spire(284,24,79)
    if b=='pines' or b=='snow':
        for x in range(0,320,19):pine(x,15,rng.randint(28,60),ink)
    if b in ('tower','tv','trees','empire','needle','spire','towers'):
        for i,h in enumerate([42,64,52,84,50]):
            block(88+i*21,17,20,h,far)
        if b=='tv':
            box(124,17,4,114,glow);oval(126,97,9,lit);box(117,94,18,3,shade)
    x=222;y=22
    if a in ('temple','pagoda','hubei','pavilion','castle','gate','wall','greatwall','wat'):
        if a in ('wall','greatwall'):
            for i in range(9):box(i*22,25+i*4,23,11,shade);box(i*22,35+i*4,12,4,lit)
        n={'temple':3,'pagoda':5,'hubei':5,'pavilion':4,'castle':4,'gate':2,'wall':2,'greatwall':2,'wat':5}[a]
        base={'temple':106,'hubei':119,'pavilion':124,'castle':118,'gate':150,'wall':124,'greatwall':93,'wat':84}.get(a,78)
        for i in range(n):
            k=base*(1-i*.135);z=y+i*(88/n)
            block(x-k*.33,z,k*.66,77/n)
            box(x-k*.43,z,k*.86,3,glow)
            roof(x,z+72/n,k,22,ink);roof(x,z+72/n+4,k*.94,19,glow if a!='temple' else shade)
        line([(x,114),(x,136)],lit,2);oval(x,133,3,glow)
        if a=='temple':
            for i in range(3):box(x-65+i*5,19+i*5,130-i*10,4,glow)
    elif a in ('pearl','tv','space','cn','skytower','bayterek'):
        for z in [-24,0,24]:line([(x+z,20),(x,69),(x,138)],lit,4 if z else 2)
        for h,r in ([(58,18),(102,12)] if a=='pearl' else [(102,18)]):
            oval(x,h,r,shade,r if a in ('pearl','bayterek')else r*.46)
            box(x-r,h,r*2,3,glow);oval(x-4,h+6,3,lit)
        if a=='pearl':
            poly([(256,20),(262,102),(278,126),(272,20)],lit)
            poly([(256,20),(262,102),(268,111),(266,20)],shade)
            for j in range(9):box(258+j*.7,28+8*j,13,1,ink)
    elif a in ('brandenburg','parthenon','ruin','arch','gateway','india'):
        count=6 if a=='brandenburg' else 8
        for i in range(count):
            z=x-61+i*122/(count-1)
            box(z-6,22,12,62,shade);box(z-6,22,7,62,lit)
            box(z-9,23,18,5,lit);box(z-9,77,18,5,glow)
        box(x-76,83,152,8,lit);box(x-69,91,138,7,shade);box(x-74,98,148,4,glow)
        if a=='brandenburg':
            box(x-36,102,72,6,lit)
            for j in range(-2,3):
                box(x+10*j-3,108,6,9,ink);oval(x+10*j+1,119,4,ink)
            line([(x,117),(x,134)],glow,2);oval(x,130,5,glow);oval(x,130,3,ink)
        elif a=='parthenon':peak(x,102,148,30,glow)
        else:
            block(x-39,20,78,88);arch(x,19,37,58,ink)
            for j in [-1,1]:spire(x+42*j,22,101,15)
            if a=='ruin':
                peak(x,107,90,25,lit)
                oval(x,109,6,ink)
    elif a in ('cathedral','basil','onion','taj','mosque','registan','capitol','flinders','metropolis','admiralty','kremlin','station','salvo'):
        for i in [-2,2,-1,1,0]:
            xx=x+i*25;h=43+(2-abs(i))*16;r=11 if i else 18
            block(xx-r,20,r*2,h)
            if a in ('cathedral','basil','onion','kremlin'):
                peak(xx,20+h,2*r+6,18,shade);oval(xx,h+40,r*.68,glow)
                peak(xx,h+42,r*1.3,13,glow);line([(xx,h+44),(xx,h+59)],glow,1.5)
            elif i==0 or abs(i)==2:dome(xx,h+20,r+3,lit if i==0 else shade)
            else:peak(xx,h+20,r*2,9,glow)
            arch(xx,20,9,22,ink)
        if a=='cathedral':
            for k in range(6):pine(120+k*8,14,30+k*7,ink)
            oval(x,83,8,glow);line([(x-4,83),(x,83),(x,89)],ink,1.7)
    elif a=='redtower':
        for i in [-1,1]:
            line([(x+37*i,18),(x+12*i,62),(x+4*i,121)],glow,4)
        for j in range(6):
            w=32-j*5;v=30+j*14
            line([(x-w,v),(x+w-4,v+14),(x-w+5,v+14),(x+w,v)],glow if j%2==0 else shade,2)
        for v,w in ((60,40),(99,19),(118,10)):
            box(x-w/2,v,w,7,glow);box(x-w/2,v+2,w,2,ink)
        box(x-2,123,4,19,glow)
        for k in range(3):box(x-2,124+k*6,4,3,shade)
        for k in range(6):block(67+17*k,20,15,15+11*(k%3),shade)
    elif a in ('eiffel','canton'):
        for j in [-1,1]:
            pts=[]
            for i in range(22):
                t=i/21;u=(1-t)**2
                p=(x+j*(3+43*u),y+t*109);pts.append(p)
                line([p,(x-j*(3+42*u),y+(t+.075)*109)],lit,1)
            line(pts,glow,4)
        for h,w in [(49,65),(77,38),(119,13)]:box(x-w/2,h,w,4,lit)
        line([(x,118),(x,144)],glow,1.8)
        if a=='canton':
            for i in range(9):
                line([(x-20+5*i,20),(x+21-5*i,117)],glow,1.8)
    elif a in ('golden','erasmus','viaduct','aqueduct','charles','pier','island','cable','wheel','lake','truss','alpine'):
        if a in ('viaduct','aqueduct','charles','pier','lake','alpine'):
            for j in range(7):
                box(j*47,8,47,48,lit);arch(j*47+23,6,35,45,ink)
                if a=='aqueduct':box(j*47,56,47,24,lit);arch(j*47+23,55,16,21,ink)
            if a in ('pier','lake'):
                block(x-19,56,38,24);roof(x,80,69,25,glow)
        else:bridge(83,263,35,85,lit)
        if a=='wheel':
            for j in range(24):
                t=j*pi/12;u=x+52*cos(t);v=75+52*sin(t)
                line([(x,75),(u,v)],glow);oval(u,v,3,lit)
            line([(x+52*cos(j*pi/12),75+52*sin(j*pi/12))for j in range(25)],glow,2)
        if a=='cable':
            line([(30,58),(320,132)],ink,2)
            for u in [135,220]:
                v=58+(u-30)*74/290;box(u,v-26,30,19,glow);box(u+3,v-18,24,8,ink);box(u+13,v-8,3,11,ink)
    elif a=='palace':
        for j in range(5):
            u=96+j*38;z=38+min(j,4-j)*26
            block(u,20,39,z,glow if j!=2 else shade)
            box(u-3,z+20,46,5,ink);roof(u+19,z+25,34,9,lit)
    elif a in ('opera','sails','junk','philharmonic'):
        for i in range(4):
            xx=121+i*37;h=[59,101,80,49][i]
            poly([(xx,27),(xx+18,h*.67),(xx+57,h+26),(xx+47,h*.59),(xx+58,27)],glow)
            poly([(xx+57,h+26),(xx+47,h*.59),(xx+58,27),(xx+36,27)],shade)
        box(100,20,201,9,ink)
    elif a in ('windmill','canal','nyhavn','cabins','rhine','chateau','townhall'):
        for i in range(7):
            h=rng.randint(28,63);u=85+i*32
            block(u,19,29,h,lit if i%2 else glow);peak(u+14,h+19,32,17,shade)
        if a in ('windmill','canal'):
            poly([(184,15),(199,92),(219,92),(234,15)],ink)
            for j in range(4):
                t=j*pi/2+.5;u=cos(t);v=sin(t)
                line([(209,84),(209+u*57,84+v*57)],glow,2)
                line([(209+u*17,84+v*17),(209+u*54,84+v*54)],lit,8)
        elif a not in ('cabins','nyhavn'):spire(x,21,111,23)
    elif a in ('torii','pisa','pyramid','mesa','outback','table','yurt'):
        if a=='torii':
            for u in [175,257]:box(u,17,10,80,lit)
            box(152,78,136,7,lit);roof(220,95,171,8,ink);box(148,92,144,6,lit)
        elif a=='pisa':
            for i in range(7):
                u=x+i*2;box(u,21+i*14,41,14,lit)
                for j in range(5):arch(u+5+j*8,21+i*14,5,11,ink)
                box(u-3,32+i*14,47,2,glow)
        elif a=='pyramid':
            for u,h in [(132,86),(235,111)]:peak(u,18,167,h,lit);poly([(u,h+18),(u+31,18),(u+84,18)],shade)
        elif a=='yurt':
            oval(x,38,62,glow,37);box(x-65,20,130,32,lit);box(x-65,47,130,5,ink);box(x-9,20,18,27,ink)
        else:
            poly([(56,19),(110,50),(129,89),(222,92),(234,68),(265,64),(291,20)],lit)
            for u in range(126,242,20):poly([(u,21),(u+9,73),(u+15,21)],shade)
    elif a=='panda':
        for u in [100,124,277,301]:
            line([(u,10),(u+7,114)],lit,4)
            for j in range(3):poly([(u,44+j*23),(u+19,63+j*23),(u+7,46+j*23)],glow)
        for u in [169,231]:oval(u,100,19,ink)
        oval(200,67,51,glow,44)
        for u in [180,220]:oval(u,68,11,ink,14);oval(u+2,71,3,glow)
        oval(200,55,7,ink,4)
    elif a in ('westminster','clock','lighthouse','campanile','minster','duomo','stephen','gothic','sagrada','twin','minaret','petronas'):
        n=1 if a in ('westminster','lighthouse','campanile','minaret') else 4 if a in ('duomo','sagrada') else 2
        for i in range(n):spire(x+36*(i-(n-1)/2),20,113-i%2*5,26)
        if a=='westminster':
            oval(x,81,11,glow);line([(x,89),(x,81),(x+6,78)],ink,2)
            for i in range(6):spire(95+i*18,20,47+i%2*7,17)
        if a=='lighthouse':poly([(x-8,101),(105,113),(105,82)],glow);box(x-12,92,24,10,glow)
        if a=='petronas':box(x-20,68,40,6,lit)
    elif a in ('maple','fern','palm','gulls','corcovado','liberty'):
        if a in ('liberty','corcovado'):
            poly([(x-26,18),(x-9,84),(x+10,84),(x+26,18)],lit);oval(x,91,10,lit)
            if a=='liberty':
                line([(x-4,73),(x-29,118)],lit,9);oval(x-31,125,6,glow)
                for i in range(7):peak(x+(i-3)*5,97-abs(i-3)*2,6,11,glow)
            else:box(x-55,77,110,7,lit)
        elif a=='gulls':
            for u,v in [(134,72),(210,108),(243,63)]:line([(u-25,v+6),(u-10,v+5),(u,v-4),(u+10,v+6),(u+25,v+11)],glow,4)
        else:
            for j in range(3):
                u=112+j*65;v=[70,116,83][j]
                line([(u-5,22),(u,v)],ink,5)
                for i in range(-3,4):
                    poly([(u,v),(u+i*12,v-abs(i)*6+17),(u+i*14,v-abs(i)*9)],glow if a=='maple' else lit)
    elif a=='colosseum':
        for i in range(3):
            for j in range(9-i*2):
                box(130+17*j,22+i*24,17,24,lit);arch(138+17*j,22+i*24,10,19,ink)
    else:
        for j in range(4):
            z=116+j*39
            block(z,20,35,[53,67,97,40][j])
        if a=='marina':
            box(115,105,151,9,glow)
            for z in [120,177,234]:block(z,18,24,86)
        elif a in ('taipei','corn','willis','khalifa','bank','needle','obelisk'):
            for i in range(6):
                w=32-i*(0 if a=='taipei' else 3)
                poly([(x-w*.4,42+i*14),(x+w*.4,42+i*14),(x+w*.5,55+i*14),(x-w*.5,55+i*14)],glow)
                box(x-w*.27,45+i*14,w*.54,6,shade)
            line([(x,126),(x,143)],glow,2)
    # The foreground rail and small windows tie the series together.
    box(0,0,320,19,ink)
    for i in range(13):
        u=rng.randrange(308);box(u,rng.randrange(3,17),rng.randrange(6,28),1,far)
    if a in ('viaduct','alpine','aqueduct'):y=80 if a=='aqueduct' else 56
    else:y=20
    offset=12 if rng.random()>.5 else -17
    for i in range(3):
        u=offset+i*41;box(u,y,39,11,glow);box(u,y+1,39,2,shade)
        for j in range(5):box(u+3+j*7,y+5,5,4,ink)
    u=offset+123;poly([(u,y),(u,y+11),(u+9,y+11),(u+23,y)],glow)
    poly([(u+3,y+5),(u+3,y+10),(u+9,y+10),(u+16,y+5)],ink)
    box(0,y-2,320,2,ink)
    im.resize((480,225),Image.Resampling.LANCZOS).save(out/(key+'.png'),optimize=True)
    return top
index={}
for group,rows in [('city',{**domestic,**world}),('country',countries),('fallback',{'default':'express sky','bridge':'golden river','viaduct':'viaduct hills','clock':'clock roofs','town':'cabins snow','pier':'lighthouse bay','night':'gulls lake','pass':'alpine peak','port':'sails bay','tower':'station roofs'})]:
    index[group]={}
    for i,(name,recipe) in enumerate(rows.items()):
        key=group+str(i)
        pal={'柏林':0,'阿拉木图':6,'上海':7,'京都':5,'巴黎':2,'伦敦':4,'北京':5,'成都':3,'东京':0,'日本':5,'德国':1}.get(name,(i*3+1)%8)
        top=paint(key,recipe,pal)
        index[group][name]=[key,top]
index['stations']=stations
(out/'index.json').write_text(json.dumps(index,ensure_ascii=False,indent=2)+'\n')
