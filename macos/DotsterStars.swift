import SwiftUI
import AppKit
import QuartzCore

// Portable neutral star field. No timer, external data or network.
struct StudioStars:View {
    @AppStorage("dotsterStarMotion") private var motion=true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body:some View {
        ZStack{
            // A low-cost static base guarantees visible stars even if an older
            // GPU/OS does not display the compositor layer.
            DotsterStarArt().opacity(motion && !reduceMotion ? 0.42:1)
            if motion && !reduceMotion{CompositedStarFlight(dark:true,active:true)}
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
struct DotsterStarArt:View{
    let dark=true
    var elapsed:Double=0
    var body:some View{Canvas{context,size in
        if size.width>0 && size.height>0{drawStars(context,size:size)}
    }.allowsHitTesting(false).accessibilityHidden(true)}
    private func drawStars(_ context:GraphicsContext,size:CGSize){
        let area=Double(size.width*size.height)
        let farCount=max(48,min(480,Int(area/3100)))
        let nearCount=max(12,min(180,Int(area/9700)))
        let brightCount=max(3,min(18,Int(area/64000)))
        let farColor=dark ? Color(red:0.79,green:0.86,blue:0.96):Color(red:0.22,green:0.30,blue:0.42)
        let nearColor=dark ? Color(red:0.97,green:0.95,blue:0.88):Color(red:0.25,green:0.28,blue:0.40)
        let farAlpha=dark ? [0.12,0.16,0.20,0.24]:[0.09,0.12,0.15,0.18]
        let nearAlpha=dark ? [0.20,0.26,0.34,0.42]:[0.15,0.20,0.25,0.30]
        drawDots(SeededBackgroundStars.distant.prefix(farCount),context:context,size:size,color:farColor,alphas:farAlpha,speed:1)
        drawDots(SeededBackgroundStars.near.prefix(nearCount),context:context,size:size,color:nearColor,alphas:nearAlpha,speed:4)
        // Fade buckets keep drawing grouped instead of one Canvas operation per star.
        // At elapsed 0 every bright star remains in the full-opacity bucket.
        let bucketCount=8
        var stars=[Path](repeating:Path(),count:bucketCount+1),cores=[Path](repeating:Path(),count:bucketCount+1)
        for item in SeededBackgroundStars.bright.prefix(brightCount){
            let pos=StarFlight.position(item,size:size,elapsed:elapsed,baseSpeed:4)
            let bucket=max(0,min(bucketCount,Int((pos.opacity*Double(bucketCount)).rounded())))
            guard bucket>0 else{continue}
            let x=pos.x,y=pos.y,r=CGFloat(item.radius)
            stars[bucket].move(to:CGPoint(x:x-r*1.6,y:y));stars[bucket].addLine(to:CGPoint(x:x+r*1.6,y:y))
            stars[bucket].move(to:CGPoint(x:x,y:y-r*1.6));stars[bucket].addLine(to:CGPoint(x:x,y:y+r*1.6))
            cores[bucket].addEllipse(in:CGRect(x:x-0.65,y:y-0.65,width:1.3,height:1.3))
        }
        for i in 1...bucketCount{
            let fade=Double(i)/Double(bucketCount)
            if !stars[i].isEmpty{context.stroke(stars[i],with:.color(nearColor.opacity((dark ? 0.40:0.26)*fade)),style:StrokeStyle(lineWidth:0.65,lineCap:.round))}
            if !cores[i].isEmpty{context.fill(cores[i],with:.color(nearColor.opacity((dark ? 0.55:0.35)*fade)))}
        }
    }
    private func drawDots(_ items:ArraySlice<BackgroundStar>,context:GraphicsContext,size:CGSize,color:Color,alphas:[Double],speed:Double){
        // Original full-alpha stars still require just four grouped paints/layer.
        // Extra fade buckets are populated only near the spawn/edge boundary.
        let bucketCount=8
        var paths=[Path](repeating:Path(),count:4*bucketCount)
        for star in items{
            let pos=StarFlight.position(star,size:size,elapsed:elapsed,baseSpeed:speed)
            let bucket=max(0,min(bucketCount,Int((pos.opacity*Double(bucketCount)).rounded())))
            guard bucket>0 else{continue}
            let x=pos.x,y=pos.y,r=CGFloat(star.radius)
            let index=star.level*bucketCount+bucket-1
            paths[index].addEllipse(in:CGRect(x:x-r,y:y-r,width:r*2,height:r*2))
        }
        for i in 0..<4{
            for j in 0..<bucketCount where !paths[i*bucketCount+j].isEmpty {
                context.fill(paths[i*bucketCount+j],with:.color(color.opacity(alphas[i]*Double(j+1)/Double(bucketCount))))
            }
        }
    }
}


// Fixed pseudo-random layout; resizing reveals more points without any time
// dependency. Arrays are generated once, not every Canvas draw.
private struct BackgroundStar {
    let x:Double;let y:Double;let radius:Double;let level:Int
}
private enum SeededBackgroundStars {
    private static func make(count:Int,seed:UInt64,minRadius:Double,maxRadius:Double)->[BackgroundStar]{
        var state=seed
        func sample()->Double {
            state=state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state>>11)/9007199254740992.0
        }
        return (0..<count).map{_ in
            let x=0.01+sample()*0.98,y=0.01+sample()*0.98
            let r=minRadius+sample()*(maxRadius-minRadius)
            let level=min(3,Int(sample()*4))
            return BackgroundStar(x:x,y:y,radius:r,level:level)
        }
    }
    static let distant=make(count:480,seed:0x9E3779B97F4A7C15,minRadius:0.53,maxRadius:0.85)
    static let near=make(count:180,seed:0xA0761D6478BD642F,minRadius:0.88,maxRadius:1.30)
    static let bright=make(count:18,seed:0xD6E8FEB86659FD93,minRadius:1.10,maxRadius:1.40)
}
/// Pure deterministic radial flight. Radius 1 is the first rectangular edge on
/// the star's fixed direction; 1.10 is safely outside. Re-enter at center,
/// invisible, then fade in. Speed is measured on a normalized 1000px field.
private struct StarFlightPosition {
    let x:CGFloat;let y:CGFloat;let opacity:Double
}
private enum StarFlight {
    static let speedMultiplier=1.5
    static func speed(_ star:BackgroundStar,base:Double)->Double{
        base*speedMultiplier*(0.82+0.12*Double(star.level))
    }
    static func smooth(_ low:Double,_ high:Double,_ x:Double)->Double{
        let t=max(0,min(1,(x-low)/(high-low)));return t*t*(3-2*t)
    }
    static func position(_ star:BackgroundStar,size:CGSize,elapsed:Double,baseSpeed:Double)->StarFlightPosition{
        guard elapsed>0,elapsed.isFinite else{return .init(x:CGFloat(star.x)*size.width,y:CGFloat(star.y)*size.height,opacity:1)}
        let dx=star.x-0.5,dy=star.y-0.5
        let radial=max(0.000001,2*max(abs(dx),abs(dy)))
        let nx=dx/radial,ny=dy/radial
        let refDistance=max(1,1000*hypot(nx,ny))
        // Distant 1.23…1.77px/s, near/bright 4.92…7.08px/s.
        let speed=StarFlight.speed(star,base:baseSpeed)
        let travel=radial+elapsed*speed/refDistance,cycleLength=1.10
        let radius=travel.truncatingRemainder(dividingBy:cycleLength)
        // The very first cycle starts in the original seeded field; new stars only
        // fade in at center after a completed outward trip. Intro opacity ramps
        // from the original exact static frame, avoiding edge pops when enabling.
        let fadeIn=travel<cycleLength ? 1:smooth(0,0.10,radius)
        let fadeOut=1-smooth(0.94,1.04,radius)
        let intro=smooth(0,2,elapsed)
        let opacity=1+(fadeIn*fadeOut-1)*intro
        return .init(x:CGFloat(0.5+nx*radius)*size.width,y:CGFloat(0.5+ny*radius)*size.height,opacity:opacity)
    }
}
// Each tiny star is composited by Core Animation, not redrawn by a SwiftUI
// timer. Position is interpolated at display refresh; the CPU only builds
// layers on size/theme or visibility changes. Invisible stars recycle offscreen.
private struct CompositedStarFlight:NSViewRepresentable {
    let dark:Bool;let active:Bool
    func makeNSView(context:Context)->StarFlightView {
        let view=StarFlightView(frame:.zero)
        view.configure(dark:dark,active:active)
        return view
    }
    func updateNSView(_ view:StarFlightView,context:Context){
        view.configure(dark:dark,active:active)
    }
}
private final class StarFlightView:NSView {
    private var dark=true
    private var active=false
    private var requestedActive=false
    private var observers:[NSObjectProtocol]=[]
    private var lastSize:CGSize = .zero
    private var elapsed:Double=0
    private var started:Double?
    private let field=CALayer()
    override var isFlipped:Bool{true}
    override init(frame:NSRect){
        super.init(frame:frame)
        wantsLayer=true
        field.masksToBounds=true
        layer?.addSublayer(field)
    }
    required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
    override func hitTest(_ point:NSPoint)->NSView?{nil}
    private func time(_ now:Double)->Double{
        elapsed+(started.map{max(0,now-$0)} ?? 0)
    }
    func configure(dark:Bool,active:Bool){
        requestedActive=active
        update(dark:dark)
    }
    private func update(dark:Bool){
        let active=requestedActive && !NSApp.isHidden && window?.isVisible==true && window?.isMiniaturized==false && window?.occlusionState.contains(.visible)==true
        guard self.dark != dark || self.active != active else{return}
        let now=CACurrentMediaTime()
        elapsed=time(now)
        started=active ? now:nil
        self.dark=dark;self.active=active
        rebuild()
    }
    override func layout(){
        super.layout()
        if bounds.size != lastSize{rebuild()}
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        let n=NotificationCenter.default
        for observer in observers{n.removeObserver(observer)};observers=[]
        if let window{
            for name in [NSWindow.didChangeOcclusionStateNotification,NSWindow.didMiniaturizeNotification,NSWindow.didDeminiaturizeNotification]{
                observers.append(n.addObserver(forName:name,object:window,queue:.main){[weak self] _ in self?.update(dark:self?.dark ?? true)})
            }
            for name in [NSApplication.didHideNotification,NSApplication.didUnhideNotification]{
                observers.append(n.addObserver(forName:name,object:NSApp,queue:.main){[weak self] _ in self?.update(dark:self?.dark ?? true)})
            }
        }
        update(dark:dark)
        if bounds.size != lastSize{rebuild()}
    }
    deinit{for observer in observers{NotificationCenter.default.removeObserver(observer)}}
    private func color(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat,_ a:CGFloat)->CGColor{
        NSColor(srgbRed:r,green:g,blue:b,alpha:a).cgColor
    }
    private func rebuild(){
        let size=bounds.size
        guard size.width>0,size.height>0,layer != nil else{return}
        let now=CACurrentMediaTime(),t=time(now)
        lastSize=size
        CATransaction.begin();CATransaction.setDisableActions(true)
        field.frame=bounds
        field.sublayers=nil
        let area=Double(size.width*size.height)
        let farCount=max(48,min(480,Int(area/3100)))
        let nearCount=max(12,min(180,Int(area/9700)))
        let brightCount=max(3,min(18,Int(area/64000)))
        let farAlpha: [CGFloat]=dark ? [0.12,0.16,0.20,0.24]:[0.09,0.12,0.15,0.18]
        let nearAlpha: [CGFloat]=dark ? [0.20,0.26,0.34,0.42]:[0.15,0.20,0.25,0.30]
        for star in SeededBackgroundStars.distant.prefix(farCount){
            let a=farAlpha[star.level]
            let c=dark ? color(0.79,0.86,0.96,a):color(0.22,0.30,0.42,a)
            add(star,size:size,baseSpeed:1,color:c,bright:false,elapsed:t,now:now)
        }
        for star in SeededBackgroundStars.near.prefix(nearCount){
            let a=nearAlpha[star.level]
            let c=dark ? color(0.97,0.95,0.88,a):color(0.25,0.28,0.40,a)
            add(star,size:size,baseSpeed:4,color:c,bright:false,elapsed:t,now:now)
        }
        for star in SeededBackgroundStars.bright.prefix(brightCount){
            let c=dark ? color(0.97,0.95,0.88,dark ? 0.40:0.26):color(0.25,0.28,0.40,0.26)
            add(star,size:size,baseSpeed:4,color:c,bright:true,elapsed:t,now:now)
        }
        CATransaction.commit()
    }
    private func add(_ star:BackgroundStar,size:CGSize,baseSpeed:Double,color:CGColor,bright:Bool,elapsed:Double,now:Double){
        let dx=star.x-0.5,dy=star.y-0.5
        let radial=max(0.000001,2*max(abs(dx),abs(dy)))
        let nx=dx/radial,ny=dy/radial
        let reference=max(1,1000*hypot(nx,ny))
        let speed=StarFlight.speed(star,base:baseSpeed)
        let cycle=1.10,duration=cycle*reference/speed
        let phase=(radial+elapsed*speed/reference).truncatingRemainder(dividingBy:cycle)
        func point(_ r:Double)->CGPoint{
            CGPoint(x:CGFloat(0.5+nx*r)*size.width,y:CGFloat(0.5+ny*r)*size.height)
        }
        let starLayer=CALayer()
        let radius=CGFloat(star.radius)
        let extent=bright ? radius*1.6+0.5:radius
        starLayer.bounds=CGRect(x:0,y:0,width:extent*2,height:extent*2)
        starLayer.position=point(phase)
        starLayer.opacity=Float(StarFlight.smooth(0,0.10,phase)*(1-StarFlight.smooth(0.94,1.04,phase)))
        if bright{
            let cross=CAShapeLayer()
            cross.frame=starLayer.bounds
            let path=CGMutablePath();let d=radius*1.6
            path.move(to:CGPoint(x:extent-d,y:extent));path.addLine(to:CGPoint(x:extent+d,y:extent))
            path.move(to:CGPoint(x:extent,y:extent-d));path.addLine(to:CGPoint(x:extent,y:extent+d))
            cross.path=path;cross.strokeColor=color;cross.fillColor=nil
            cross.lineWidth=0.65;cross.lineCap = .round
            let core=CALayer();core.bounds=CGRect(x:0,y:0,width:1.3,height:1.3)
            core.position=CGPoint(x:extent,y:extent);core.cornerRadius=0.65
            core.backgroundColor=dark ? self.color(0.97,0.95,0.88,0.55):self.color(0.25,0.28,0.40,0.35)
            starLayer.addSublayer(cross);starLayer.addSublayer(core)
        }else{
            starLayer.cornerRadius=radius;starLayer.backgroundColor=color
        }
        field.addSublayer(starLayer)
        guard active else{return}
        let move=CABasicAnimation(keyPath:"position")
        move.fromValue=NSValue(point:point(0));move.toValue=NSValue(point:point(cycle))
        move.duration=duration;move.timingFunction=CAMediaTimingFunction(name:.linear)
        let fade=CAKeyframeAnimation(keyPath:"opacity")
        fade.values=[0,1,1,0,0]
        fade.keyTimes=[0,NSNumber(value:0.10/cycle),NSNumber(value:0.94/cycle),NSNumber(value:1.04/cycle),1]
        fade.timingFunctions=[CAMediaTimingFunction(name:.easeInEaseOut),CAMediaTimingFunction(name:.linear),CAMediaTimingFunction(name:.easeInEaseOut),CAMediaTimingFunction(name:.linear)]
        fade.duration=duration
        let group=CAAnimationGroup()
        group.animations=[move,fade];group.duration=duration
        group.repeatCount = .infinity
        group.beginTime=starLayer.convertTime(now,from:nil)-phase/cycle*duration
        group.timingFunction=CAMediaTimingFunction(name:.linear)
        starLayer.add(group,forKey:"flight")
    }
}
