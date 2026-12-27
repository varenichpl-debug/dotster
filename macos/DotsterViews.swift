import SwiftUI
import AppKit

enum DotsterLeftKind{
    case schedule,waiting,review,unknown,blocked
    var accent:Color{
        switch self{
        case .schedule:return Color(red:0.77,green:0.65,blue:0.94)
        case .waiting:return studioWait
        case .review:return studioReview
        case .unknown:return studioGrey
        case .blocked:return Color(red:0.89,green:0.51,blue:0.57)
        }
    }
    static func classify(_ task:DotsterTask)->Self{
        if task.status=="review"{return .review}
        if ["blocked","failed"].contains(task.status){return .blocked}
        if task.status=="unknown"{return .unknown}
        if task.scheduleDate != nil && task.pendingSchedule{return .schedule}
        return .waiting
    }
}
extension DotsterTask{
    var pendingSchedule:Bool{["queued","waiting","deferred"].contains(status)}
    var scheduleDate:Date?{scheduledAt.flatMap(dotsterISODate)}
    var scheduleName:String{scheduleTitle?.isEmpty==false ? scheduleTitle!:title}
    var scheduleLabel:String{scheduleDate.map{$0>Date() && pendingSchedule} == true ? "Запланировано":label}
    var isLeftDeferred:Bool{pendingSchedule}
    var displayStatus:String{
        if DotsterLeftKind.classify(self) == .schedule{
            return "ПЛАН · "+(status=="waiting" ? "ОЖИДАЕТ":label.uppercased())
        }
        return label.uppercased()
    }
    var scheduleClock:String?{scheduleDate.map{DotsterDates.clock.string(from:$0)}}
}
enum DotsterDates{
    static var calendar:Calendar{var c=Calendar(identifier:.gregorian);c.timeZone = .current;c.firstWeekday=2;return c}
    static let keyFormatter:DateFormatter={let f=DateFormatter();f.calendar=calendar;f.locale=Locale(identifier:"en_US_POSIX");f.timeZone = .current;f.dateFormat="yyyy-MM-dd";return f}()
    static let month:DateFormatter={let f=DateFormatter();f.calendar=calendar;f.locale=Locale(identifier:"ru_RU");f.timeZone = .current;f.dateFormat="LLLL yyyy";return f}()
    static let day:DateFormatter={let f=DateFormatter();f.calendar=calendar;f.locale=Locale(identifier:"ru_RU");f.timeZone = .current;f.dateFormat="d MMMM, EEEE";return f}()
    static let clock:DateFormatter={let f=DateFormatter();f.calendar=calendar;f.locale=Locale(identifier:"ru_RU");f.timeZone = .current;f.dateFormat="HH:mm";return f}()
    static func key(_ d:Date)->String{keyFormatter.string(from:d)}
    static func first(_ d:Date)->Date{calendar.dateInterval(of:.month,for:d)?.start ?? d}
    static func weeks(_ m:Date)->[[Date?]]{
        let d=first(m),offset=(calendar.component(.weekday,from:d)+5)%7
        let n=calendar.range(of:.day,in:.month,for:d)?.count ?? 31
        let count=(offset+n+6)/7
        let cells=(0..<(count*7)).map{i->Date? in i>=offset && i<offset+n ? calendar.date(byAdding:.day,value:i-offset,to:d):nil}
        return (0..<count).map{i in Array(cells[(i*7)..<(i*7+7)])}
    }
    static func schedule(_ rows:[DotsterTask])->[String:[DotsterTask]]{
        var by:[String:[DotsterTask]]=[:]
        for task in rows{if let date=task.scheduleDate{by[key(date),default:[]].append(task)}}
        for k in by.keys{by[k]?.sort{a,b in a.scheduleDate==b.scheduleDate ? a.id<b.id:(a.scheduleDate ?? .distantFuture)<(b.scheduleDate ?? .distantFuture)}}
        return by
    }
    static func journal(_ rows:[DotsterTask],today:Date=Date())->[DotsterTask]{
        rows.filter{calendar.isDate($0.created,inSameDayAs:today) && !($0.scheduleDate != nil && $0.pendingSchedule)}.sorted{$0.created>$1.created}
    }
}
// Native arbitration: single, double and hold have mutually exclusive outcomes.
// User can also use visible toolbar icons; accessibility doesn't require a gesture.
@MainActor struct DotsterAvatarGesture:NSViewRepresentable{
    let single:()->Void;let double:()->Void;let hold:()->Void
    final class ClickView:NSView{
        var single:()->Void={};var double:()->Void={};var hold:()->Void={}
        private var pending:DispatchWorkItem?,holding:DispatchWorkItem?
        private var down:CGPoint?
        private var fired=false,count=1
        override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
        override func mouseDown(with event:NSEvent){
            cancelHold()
            if event.clickCount>1{pending?.cancel();pending=nil}
            down=event.locationInWindow;count=event.clickCount;fired=false
            guard count==1 else{return}
            let work=DispatchWorkItem{[weak self] in
                guard let self,self.down != nil,!self.fired else{return}
                self.fired=true;self.pending?.cancel();self.pending=nil;self.hold()
            };holding=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.72,execute:work)
        }
        override func mouseDragged(with event:NSEvent){
            if let p=down,hypot(event.locationInWindow.x-p.x,event.locationInWindow.y-p.y)>8{cancelHold();pending?.cancel();pending=nil}
        }
        override func mouseUp(with event:NSEvent){
            let tap=down != nil && !fired
            cancelHold()
            guard tap else{return}
            if count==2{pending?.cancel();pending=nil;double()}
            else if count==1{
                pending?.cancel()
                let work=DispatchWorkItem{[weak self] in self?.single()}
                pending=work;DispatchQueue.main.asyncAfter(deadline:.now()+NSEvent.doubleClickInterval,execute:work)
            }
        }
        func cancelHold(){holding?.cancel();holding=nil;down=nil}
        func cancelAll(){cancelHold();pending?.cancel();pending=nil}
        override func viewWillMove(toWindow newWindow:NSWindow?){if newWindow==nil{cancelAll()};super.viewWillMove(toWindow:newWindow)}
    }
    func makeNSView(context:Context)->ClickView{let v=ClickView();v.single=single;v.double=double;v.hold=hold;return v}
    func updateNSView(_ v:ClickView,context:Context){v.single=single;v.double=double;v.hold=hold}
    static func dismantleNSView(_ v:ClickView,coordinator:()){v.cancelAll()}
}

enum DotsterCalendarTab:String,CaseIterable{case schedule="Запланировано",today="Сегодня"}
struct DotsterCalendarView:View {
    let tasks:[DotsterTask];let close:()->Void;let open:(DotsterTask)->Void
    var initialTab:DotsterCalendarTab = .schedule
    @State private var tab:DotsterCalendarTab = .schedule
    @State private var month=DotsterDates.first(Date())
    @State private var detailDay:String?=nil
    @State private var initialized=false
    private var schedule:[String:[DotsterTask]]{DotsterDates.schedule(tasks)}
    var body:some View {
        GeometryReader{g in
            let w=max(1,min(2200,g.size.width)),h=max(1,min(1800,g.size.height)),compact=w<720 || h<500
            let pad:CGFloat=compact ? 12:22
            let cw=max(1,w-pad*2),ch=max(1,h-pad*2)
            ZStack{
                studioBackground;StudioStars()
                VStack(spacing:compact ? 8:12){
                    HStack(spacing:9){
                        Button(action:close){Image(systemName:"xmark").frame(width:30,height:30).background(.white.opacity(0.06),in:Circle())}.buttonStyle(.plain)
                            .keyboardShortcut(.escape,modifiers:[]).accessibilityLabel("Закрыть календарь")
                        VStack(alignment:.leading,spacing:2){
                            Text("Календарь задач").font(.system(size:compact ? 17:23,weight:.semibold)).lineLimit(1)
                            Text("Локальное время").font(.caption).foregroundStyle(studioGrey)
                        }
                        Spacer(minLength:2)
                        HStack(spacing:4){ForEach(DotsterCalendarTab.allCases,id:\.self){item in
                            Button{tab=item;detailDay=nil}label:{
                                Text(item.rawValue).font(.system(size:compact ? 10:12,weight:.medium))
                                    .padding(.horizontal,compact ? 7:12).padding(.vertical,7)
                                    .foregroundStyle(tab==item ? studioAccent:studioGrey)
                                    .background(tab==item ? studioAccent.opacity(0.17):Color.clear,in:RoundedRectangle(cornerRadius:7))
                            }.buttonStyle(.plain)
                        }}.padding(3).background(studioSurface,in:RoundedRectangle(cornerRadius:9))
                    }
                    if tab == .schedule{calendar(compact:compact)}else{journal.frame(width:min(cw,960))}
                }.frame(width:cw,height:ch,alignment:.top)
                if let day=detailDay{
                    Color.black.opacity(0.36).onTapGesture{detailDay=nil}
                    dayDetail(day).frame(width:max(1,min(520,w-24)),height:max(1,min(480,h-24)))
                }
            }.frame(width:w,height:h).clipped()
        }.onAppear{if !initialized{initialized=true;tab=initialTab}}
    }
    private func move(_ step:Int){if let d=DotsterDates.calendar.date(byAdding:.month,value:step,to:month){month=DotsterDates.first(d);detailDay=nil}}
    private func calendar(compact:Bool)->some View {
        let weeks=DotsterDates.weeks(month),by=schedule
        let keys=Set(weeks.flatMap{$0}.compactMap{$0}.map(DotsterDates.key))
        let count=keys.reduce(0){$0+(by[$1]?.count ?? 0)}
        return VStack(spacing:6){
            HStack{
                Button{move(-1)}label:{Image(systemName:"chevron.left").frame(width:25,height:25)}.buttonStyle(.plain)
                Text(DotsterDates.month.string(from:month).capitalized).font(.system(size:compact ? 15:18,weight:.semibold)).foregroundStyle(studioInk)
                Button{move(1)}label:{Image(systemName:"chevron.right").frame(width:25,height:25)}.buttonStyle(.plain)
                Spacer();Text("\(count) назначено").font(.caption).foregroundStyle(studioGrey)
                Button{month=DotsterDates.first(Date())}label:{Image(systemName:"arrow.uturn.backward").frame(width:25,height:25)}.buttonStyle(.plain).help("Текущий месяц")
            }.foregroundStyle(studioAccent)
            HStack(spacing:5){ForEach(["Пн","Вт","Ср","Чт","Пт","Сб","Вс"],id:\.self){Text($0).font(.caption2).foregroundStyle(studioGrey).frame(maxWidth:.infinity)}}
            GeometryReader{grid in
                let gap:CGFloat=compact ? 4:6
                let row=max(compact ? 88:54,floor((grid.size.height-CGFloat(weeks.count-1)*gap-1)/CGFloat(weeks.count)))
                let count=row>=144 ? 3:2
                ScrollView(.vertical,showsIndicators:true){
                    VStack(spacing:gap){
                        ForEach(Array(weeks.enumerated()),id:\.offset){_,week in
                            HStack(spacing:gap){ForEach(Array(week.enumerated()),id:\.offset){_,date in
                                if let date{cell(date,rows:by[DotsterDates.key(date)] ?? [],height:row,limit:count)}
                                else{Color.clear.frame(maxWidth:.infinity).frame(height:row)}
                            }}
                        }
                    }
                }
            }
            Text("Только явно назначенные даты. Не запускает задачи автоматически.").font(.caption2).foregroundStyle(studioGrey).frame(maxWidth:.infinity,alignment:.leading).lineLimit(1)
        }
    }
    private func cell(_ date:Date,rows:[DotsterTask],height:CGFloat,limit:Int)->some View {
        let k=DotsterDates.key(date),today=DotsterDates.calendar.isDateInToday(date),dense=height<100
        return Button{detailDay=k}label:{
            VStack(alignment:.leading,spacing:dense ? 2:5){
                HStack{
                    Text(String(DotsterDates.calendar.component(.day,from:date))).font(.system(size:dense ? 12:15,weight:today ? .bold:.medium)).foregroundStyle(today ? studioAccent:studioInk)
                    Spacer(minLength:0);if rows.count>limit{Text("+\(rows.count-limit)").font(.caption2).foregroundStyle(studioAccent)}
                }
                ForEach(Array(rows.prefix(limit))){r in
                    if height<70{
                        HStack(spacing:3){Text(r.scheduleClock ?? "").font(.system(size:8.5,weight:.semibold)).foregroundStyle(r.done ? studioReview:studioAccent)
                            Text(r.scheduleName).font(.system(size:9)).lineLimit(1).foregroundStyle(studioInk);Spacer(minLength:0)}
                    }else{
                        VStack(alignment:.leading,spacing:1){
                            HStack(spacing:3){Text(r.scheduleClock ?? "").font(.system(size:dense ? 9:10,weight:.semibold)).foregroundStyle(r.done ? studioReview:studioAccent);Spacer(minLength:0);if r.done{Image(systemName:r.status=="complete" ? "checkmark.circle.fill":"xmark.circle").font(.caption2).foregroundStyle(studioReview)}}
                            Text(r.scheduleName).font(.system(size:dense ? 9.5:11,weight:.medium)).foregroundStyle(studioInk).lineLimit(height>=112 && rows.count<=2 ? 2:1)
                        }
                    }
                };Spacer(minLength:0)
            }.padding(dense ? 4:8).frame(maxWidth:.infinity,alignment:.topLeading).frame(height:height,alignment:.topLeading)
                .background(rows.isEmpty ? studioSurface.opacity(0.32):studioAccent.opacity(0.12),in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(today ? studioAccent:rows.isEmpty ? studioGrey.opacity(0.15):studioAccent.opacity(0.33),lineWidth:today ? 1.5:1))
                .contentShape(Rectangle()).clipped()
        }.buttonStyle(.plain).help(rows.map{($0.scheduleClock ?? "")+" · "+$0.scheduleName+" · "+$0.scheduleLabel}.joined(separator:"\n"))
    }
    private var journal:some View{
        let rows=DotsterDates.journal(tasks)
        return VStack(alignment:.leading,spacing:10){
            Text(DotsterDates.day.string(from:Date()).capitalized).font(.headline)
            Text("Зарегистрировано сегодня · \(rows.count)").font(.caption).foregroundStyle(studioGrey)
            if rows.isEmpty{empty("Сегодня ещё не зарегистрировано задач.")}
            else{ScrollView{LazyVStack(spacing:7){ForEach(rows){item($0,scheduled:false)}}}.scrollIndicators(.visible)}
            Text("Дневной журнал, не расписание.").font(.caption2).foregroundStyle(studioGrey)
        }.frame(maxHeight:.infinity,alignment:.top)
    }
    private func dayDetail(_ day:String)->some View{
        let rows=schedule[day] ?? []
        return VStack(alignment:.leading,spacing:10){
            HStack{Text(day).font(.title2.bold());Spacer();Button{detailDay=nil}label:{Image(systemName:"xmark.circle.fill").font(.title2)}.buttonStyle(.plain)}
            Text("Назначено · \(rows.count)").font(.caption).foregroundStyle(studioAccent)
            if rows.isEmpty{empty("На эту дату ничего не назначено.")}
            else{ScrollView{LazyVStack(spacing:7){ForEach(rows){item($0,scheduled:true)}}}.scrollIndicators(.visible)}
            Text("Сохранённое расписание и последний статус.").font(.caption2).foregroundStyle(studioGrey)
        }.padding(16).background(studioSurface,in:RoundedRectangle(cornerRadius:15)).overlay(RoundedRectangle(cornerRadius:15).strokeBorder(studioAccent.opacity(0.3),lineWidth:1))
    }
    private func empty(_ text:String)->some View{
        VStack(spacing:9){Image(systemName:"calendar.badge.minus").font(.title2);Text(text).font(.caption)}
            .foregroundStyle(studioGrey).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private func item(_ t:DotsterTask,scheduled:Bool)->some View{
        Button{detailDay=nil;open(t)}label:{
            HStack(alignment:.top,spacing:8){
                Circle().fill(t.done ? studioReview:DotsterLeftKind.classify(t).accent).frame(width:6,height:6).padding(.top,5)
                VStack(alignment:.leading,spacing:4){
                    Text(scheduled ? t.scheduleName:t.title).font(.system(size:13,weight:.medium)).foregroundStyle(studioInk)
                    Text(scheduled ? ((t.scheduleClock ?? "")+" · "+t.scheduleLabel):t.label).font(.caption).foregroundStyle(studioGrey)
                };Spacer();Image(systemName:"chevron.right").font(.caption2).foregroundStyle(studioGrey)
            }.padding(11).frame(maxWidth:.infinity,alignment:.leading).background(studioSurface.opacity(0.85),in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain)
    }
}

struct DotsterMapView:View{
    let projects:[DotsterProject];let tasks:[DotsterTask]
    let close:()->Void;let open:(DotsterProject)->Void
    var body:some View{
        GeometryReader{g in
            let w=max(1,min(2200,g.size.width)),h=max(1,min(1800,g.size.height)),tight=w<720
            ZStack{studioBackground;StudioStars()
                VStack(spacing:12){
                    HStack{Button(action:close){Image(systemName:"xmark").frame(width:30,height:30).background(.white.opacity(0.08),in:Circle())}.buttonStyle(.plain).keyboardShortcut(.escape,modifiers:[])
                        Text("Карта проектов").font(.system(size:tight ? 19:25,weight:.semibold));Spacer()
                        Text("\(projects.count) проектов").font(.caption).foregroundStyle(studioGrey)}
                    if projects.isEmpty{
                        VStack(spacing:12){DotsterAvatar(size:112);Text("Карта пока пуста").font(.headline)
                            Text("Подтверждённые проекты появятся здесь после записи через локальный CLI.").font(.caption).foregroundStyle(studioGrey).multilineTextAlignment(.center)}
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                    }else{
                        HStack(spacing:20){
                            VStack(spacing:10){DotsterAvatar(size:tight ? 84:120);Text("Проекты").font(.headline)}
                                .frame(width:tight ? 110:160)
                            RoundedRectangle(cornerRadius:1).fill(studioAccent.opacity(0.4)).frame(width:2)
                            ScrollView{LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:tight ? 1:2),spacing:10){
                                ForEach(projects){p in Button{open(p)}label:{
                                    let rows=tasks.filter{$0.project==p.id}
                                    VStack(alignment:.leading,spacing:8){
                                        HStack{Image(systemName:"folder").foregroundStyle(studioAccent);Text(p.title).font(.headline).foregroundStyle(studioInk);Spacer()}
                                        Text(p.detail.isEmpty ? "Описание не задано":p.detail).font(.caption).foregroundStyle(studioGrey).lineLimit(3)
                                        Text("\(rows.count) задач · \(rows.filter{$0.running}.count) в работе").font(.caption2).foregroundStyle(studioAccent)
                                    }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                                        .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(studioAccent.opacity(0.7),lineWidth:1))
                                }.buttonStyle(.plain)}
                            }}
                        }
                    }
                }.frame(width:max(1,w-32),height:max(1,h-32),alignment:.top)
            }.frame(width:w,height:h).clipped()
        }
    }
}
struct DotsterSettingsView:View{
    @AppStorage("dotsterStarMotion") private var moving=true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            Text("Фон · Звёзды").font(.headline)
            Toggle("Медленное движение звёзд",isOn:$moving).toggleStyle(.checkbox)
            if reduceMotion{Text("Системная настройка «Уменьшение движения» включает статичный фон.").font(.caption).foregroundStyle(studioGrey)}
            Text("Звёзды всегда видны. При скрытии окна анимация останавливается; при выключении остаётся статичный фон.").font(.caption).foregroundStyle(studioGrey)
            Divider()
            Text("Dotster · 1.1.0 beta.1").font(.headline)
            Text("Локальные записи; никаких автоматических подключений к ChatGPT, телеметрии или внешних серверов.").font(.caption).foregroundStyle(studioGrey)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
