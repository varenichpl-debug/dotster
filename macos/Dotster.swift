import SwiftUI
import AppKit
import Darwin

// Dotster edition: independent local data, no network services or process launchers.
struct DotsterTask: Codable, Identifiable, Equatable {
    let id: String
    var title: String
    var status: String
    var progress: Int?
    var detail: String
    var tool: String
    var project: String?
    var resume: String?
    var etaSeconds: Int?
    var scheduledAt:String? = nil
    var scheduleTitle:String? = nil
    let created: Date
    var updated: Date
    var done: Bool { status == "complete" || status == "cancelled" }
    var running: Bool { status == "running" }
    var label: String {
        switch status {
        case "running": return "В работе"
        case "queued": return "В очереди"
        case "review": return "На проверке"
        case "waiting": return "Жду ответа"
        case "blocked": return "Заблокировано"
        case "deferred": return "Отложено"
        case "failed": return "Ошибка"
        case "complete": return "Готово"
        case "cancelled": return "Отменено"
        default: return "Статус неизвестен"
        }
    }
}
struct DotsterProject: Codable, Identifiable, Equatable {
    let id: String; var title: String; var detail: String; var updated: Date
}
struct DotsterState: Codable, Equatable {
    var schema = 1
    var lastTaskWrite:String? = nil
    var tasks: [String:DotsterTask] = [:]
    var projects: [String:DotsterProject] = [:]
}
struct DotsterError: Error, LocalizedError {
    let text: String
    var errorDescription: String? { text }
}
final class DotsterStore {
    let directory: URL
    private var stateURL: URL { directory.appendingPathComponent("state.json") }
    private var lockURL: URL { directory.appendingPathComponent("state.lock") }
    init(directory: URL? = nil) throws {
        if let directory { self.directory = directory }
        else {
            guard let support=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else {
                throw DotsterError(text:"Не найдена папка Application Support")
            }
            self.directory=support.appendingPathComponent("Dotster",isDirectory:true)
        }
        try FileManager.default.createDirectory(at:self.directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var info=stat()
        guard lstat(self.directory.path,&info)==0, (info.st_mode & S_IFMT)==S_IFDIR, info.st_uid==getuid(),
              (info.st_mode & 0o077)==0 else {
            throw DotsterError(text:"Небезопасные права папки данных; ожидается личная папка владельца с режимом 700")
        }
        try withLock {
            var current=stat()
            if lstat(stateURL.path,&current)==0 { _=try readUnlocked() }
            else if errno==ENOENT{try writeUnlocked(DotsterState())}
            else{throw DotsterError(text:"Не удалось проверить локальное состояние")}
        }
    }
    private func withLock<T>(_ body:() throws -> T) throws -> T {
        let fd=open(lockURL.path,O_CREAT|O_RDWR|O_NOFOLLOW,mode_t(0o600))
        guard fd>=0 else { throw DotsterError(text:"Не удалось открыть локальную блокировку") }
        defer { close(fd) }
        var info=stat()
        guard fstat(fd,&info)==0,(info.st_mode&S_IFMT)==S_IFREG,info.st_uid==getuid(),(info.st_mode&0o077)==0,
              flock(fd,LOCK_EX)==0 else { throw DotsterError(text:"Небезопасная блокировка данных") }
        defer { flock(fd,LOCK_UN) }
        return try body()
    }
    private func readUnlocked() throws -> DotsterState {
        var info=stat()
        guard lstat(stateURL.path,&info)==0,(info.st_mode&S_IFMT)==S_IFREG,info.st_uid==getuid(),(info.st_mode&0o077)==0,
              info.st_size<=20_000_000 else { throw DotsterError(text:"Небезопасный или слишком большой файл состояния") }
        let decoder=JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let c=try decoder.singleValueContainer()
            if let text=try? c.decode(String.self),let date=dotsterISODate(text){return date}
            // Mac 1.0 saved Apple reference-date seconds. Preserve old stores.
            if let seconds=try? c.decode(Double.self),seconds.isFinite{return Date(timeIntervalSinceReferenceDate:seconds)}
            throw DotsterError(text:"Неверная дата в локальной базе")
        }
        let state=try decoder.decode(DotsterState.self,from:Data(contentsOf:stateURL))
        guard state.schema==1 else{throw DotsterError(text:"Неподдерживаемая версия локальной базы")}
        return state
    }
    private func writeUnlocked(_ state:DotsterState) throws {
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];encoder.dateEncodingStrategy = .iso8601
        let bytes=try encoder.encode(state)
        guard bytes.count<=20_000_000 else { throw DotsterError(text:"Достигнут предел локальной базы") }
        try bytes.write(to:stateURL,options:.atomic)
        guard chmod(stateURL.path,0o600)==0 else { throw DotsterError(text:"Не удалось защитить файл состояния") }
        guard try Data(contentsOf:stateURL)==bytes else{throw DotsterError(text:"Запись не подтверждена; повторите ту же команду")}
        _=try readUnlocked()
    }
    func read() throws -> DotsterState { try withLock { try readUnlocked() } }
    func change(_ update:(inout DotsterState)throws->Void) throws {
        try withLock { var state=try readUnlocked();try update(&state);try writeUnlocked(state) }
    }
}
func dotsterISODate(_ text:String)->Date?{
    guard text.count<=64,text.range(of:"^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}(\\.\\d+)?(Z|[+-]\\d{2}:\\d{2})$",options:.regularExpression) != nil else{return nil}
    let f=ISO8601DateFormatter();f.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
    return f.date(from:text) ?? ISO8601DateFormatter().date(from:text)
}
let acceptedStatuses:Set<String>=["running","queued","review","waiting","blocked","deferred","failed","complete","cancelled","unknown"]
func validIdentifier(_ text:String)->Bool { text.range(of:"^[A-Za-z0-9._-]{1,80}$",options:.regularExpression) != nil }
func checked(_ text:String,limit:Int) throws -> String {
    guard !text.isEmpty,text.count<=limit else { throw DotsterError(text:"Пустое или слишком длинное значение") }
    return text
}
func parseOptions(_ words:ArraySlice<String>,allowed:Set<String>)throws->[String:String]{
    let words=Array(words);var result:[String:String]=[:];var i=0
    while i<words.count {
        let key=words[i]
        guard allowed.contains(key),result[key]==nil,i+1<words.count else { throw DotsterError(text:"Неизвестный или неполный параметр: "+key) }
        result[key]=words[i+1];i+=2
    }
    return result
}
let cliHelp="""
Dotster — локальный CLI (вызов: исполняемый файл --cli ...)
  bootstrap
  show
  task ID "Название" STATUS [--progress 0..100] [--detail "Этап"] [--tool "Приложение"] [--project ID] [--resume-prompt "Продолжение"] [--eta-seconds N] [--scheduled-at ISO8601|unknown] [--schedule-title "Короткое название"]
  project ID "Название" [--detail "Описание"]
  self-test
STATUS: running, queued, review, waiting, blocked, deferred, failed, complete, cancelled, unknown
Процент без --progress сохраняется. Для явного сброса: --progress unknown.
Расписание записывается только явно: --scheduled-at 2026-01-15T10:00:00+03:00; --scheduled-at unknown очищает. Не запускает работу автоматически.
"""
@discardableResult
func runDotsterCLI(_ args:[String],store:DotsterStore) throws -> String {
    guard let command=args.first else {return cliHelp}
    switch command {
    case "bootstrap": guard args.count==1 else{throw DotsterError(text:cliHelp)};return "Локальная база готова."
    case "show":
        guard args.count==1 else{throw DotsterError(text:cliHelp)}
        let e=JSONEncoder();e.outputFormatting=[.prettyPrinted,.sortedKeys];e.dateEncodingStrategy = .iso8601
        return String(decoding:try e.encode(store.read()),as:UTF8.self)
    case "task":
        guard args.count>=4,validIdentifier(args[1]),acceptedStatuses.contains(args[3]) else{throw DotsterError(text:cliHelp)}
        let id=args[1],title=try checked(args[2],limit:200),status=args[3]
        let opt=try parseOptions(args.dropFirst(4),allowed:["--progress","--detail","--tool","--system","--project","--resume-prompt","--eta-seconds","--scheduled-at","--schedule-title"])
        guard opt["--tool"]==nil || opt["--system"]==nil else{throw DotsterError(text:"Укажите --tool или --system, не оба")}
        var progress:Int?=nil;let hasProgress=opt["--progress"] != nil
        if let value=opt["--progress"],value != "unknown" {
            guard let n=Int(value),(0...100).contains(n) else{throw DotsterError(text:"Прогресс должен быть от 0 до 100 либо unknown")}
            guard status=="complete" || n<100 else{throw DotsterError(text:"100% допускается только при статусе complete")}
            progress=n
        }
        var eta:Int?=nil
        if let value=opt["--eta-seconds"] {
            guard let n=Int(value),(0...604800).contains(n) else{throw DotsterError(text:"Оценка времени: 0...604800 секунд")};eta=n==0 ? nil:n
        }
        if let project=opt["--project"], !validIdentifier(project){throw DotsterError(text:"Некорректный ID проекта")}
        if let when=opt["--scheduled-at"],when != "unknown",dotsterISODate(when)==nil{
            throw DotsterError(text:"Дата: ISO 8601 с явным часовым поясом, например 2026-01-15T10:00:00+03:00")
        }
        if let title=opt["--schedule-title"]{_=try checked(title,limit:200);if opt["--scheduled-at"]=="unknown"{throw DotsterError(text:"Нельзя задать название при сбросе расписания")}}

        try store.change {state in
            if let project=opt["--project"],state.projects[project]==nil{throw DotsterError(text:"Сначала создайте проект")}
            let now=Date()
            var t=state.tasks[id] ?? DotsterTask(id:id,title:title,status:status,progress:nil,detail:"",tool:"",project:nil,resume:nil,etaSeconds:nil,created:now,updated:now)
            let wasComplete=t.status=="complete"
            t.title=title;t.status=status;t.updated=now
            if status=="complete"{t.progress=100;t.etaSeconds=nil}
            else if hasProgress{t.progress=progress}
            else if wasComplete || t.progress==100{t.progress=nil}
            if let d=opt["--detail"] {t.detail=String(d.prefix(4000))}
            if let tool=opt["--tool"] ?? opt["--system"] {t.tool=String(tool.prefix(80))}
            if let project=opt["--project"] {t.project=project}
            if let resume=opt["--resume-prompt"] {t.resume=String(resume.prefix(4000))}
            if opt["--eta-seconds"] != nil && status != "complete" {t.etaSeconds=eta}
            if let when=opt["--scheduled-at"] {
                t.scheduledAt=when=="unknown" ? nil:when
                if when=="unknown"{t.scheduleTitle=nil}
            }
            if let title=opt["--schedule-title"]{
                guard t.scheduledAt != nil else{throw DotsterError(text:"Сначала назначьте дату через --scheduled-at")}
                t.scheduleTitle=title
            }
            state.tasks[id]=t
            state.lastTaskWrite=ISO8601DateFormatter().string(from:now)
        }
        return "Обновлено: "+id+" · "+status+" · verified:true"
    case "project":
        guard args.count>=3,validIdentifier(args[1]) else{throw DotsterError(text:cliHelp)}
        let id=args[1],title=try checked(args[2],limit:200)
        let opt=try parseOptions(args.dropFirst(3),allowed:["--detail"])
        try store.change{state in
            let detail=opt["--detail"] ?? state.projects[id]?.detail ?? ""
            state.projects[id]=DotsterProject(id:id,title:title,detail:String(detail.prefix(4000)),updated:Date())
        }
        return "Проект обновлён: "+id
    default:throw DotsterError(text:cliHelp)
    }
}
func dotsterSelfTest() throws -> String {
    let base=FileManager.default.temporaryDirectory.appendingPathComponent("dotster-test-"+UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:base,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer{try? FileManager.default.removeItem(at:base)}
    let a=try DotsterStore(directory:base.appendingPathComponent("A")),b=try DotsterStore(directory:base.appendingPathComponent("B"))
    guard try a.read()==DotsterState(),try b.read()==DotsterState() else{throw DotsterError(text:"Новая база не пустая")}
    _=try runDotsterCLI(["project","test","Тестовый проект","--detail","Изоляция"],store:a)
    guard try a.read().lastTaskWrite==nil else{throw DotsterError(text:"Проект ошибочно обновил связь")}
    let proof=try runDotsterCLI(["task","test","Тест","running","--progress","25","--project","test"],store:a)
    guard proof.contains("verified:true"),let sent=try a.read().lastTaskWrite,let date=dotsterISODate(sent),abs(Date().timeIntervalSince(date))<3 else{throw DotsterError(text:"Запись не подтверждена")}
    _=try runDotsterCLI(["show"],store:a)
    guard try a.read().lastTaskWrite==sent else{throw DotsterError(text:"Чтение ошибочно обновило связь")}
    _=try runDotsterCLI(["task","test","Тест","running","--detail","Обновление"],store:a)
    guard try a.read().tasks["test"]?.progress==25,try b.read()==DotsterState() else{throw DotsterError(text:"Проверка изоляции или процента не прошла")}
    _=try runDotsterCLI(["task","test","Тест","review"],store:a)
    _=try runDotsterCLI(["task","test","Тест","complete"],store:a)
    guard try a.read().tasks["test"]?.progress==100 else{throw DotsterError(text:"Проверка завершения не прошла")}
    _=try runDotsterCLI(["task","test","Тест","running","--progress","unknown"],store:a)
    guard try a.read().tasks["test"]?.progress==nil,try b.read()==DotsterState() else{throw DotsterError(text:"Проверка сброса или изоляции не прошла")}
    _=try runDotsterCLI(["task","test","Тест","waiting","--scheduled-at","2026-01-15T10:00:00+03:00","--schedule-title","Назначение"],store:a)
    _=try runDotsterCLI(["task","test","Тест","review"],store:a)
    guard try a.read().tasks["test"]?.scheduledAt=="2026-01-15T10:00:00+03:00",
          try a.read().tasks["test"]?.scheduleTitle=="Назначение" else{throw DotsterError(text:"Дата потерялась при смене статуса")}
    do{_=try runDotsterCLI(["task","test","Тест","waiting","--scheduled-at","2026-01-15T10:00:00"],store:a);throw DotsterError(text:"Тест не отклонил дату без пояса")}catch let e as DotsterError{if e.text.hasPrefix("Тест"){throw e}}
    _=try runDotsterCLI(["task","test","Тест","waiting","--scheduled-at","unknown"],store:a)
    guard try a.read().tasks["test"]?.scheduledAt==nil,try a.read().tasks["test"]?.scheduleTitle==nil else{throw DotsterError(text:"Дата не сбросилась")}
    // Restore a 1.0 numeric-date file in an isolated store, then read the current portable schema.
    let old=JSONEncoder();old.outputFormatting=[.sortedKeys]
    let oldData=try old.encode(a.read())
    let legacy=base.appendingPathComponent("A/state.json")
    try oldData.write(to:legacy,options:.atomic);_ = chmod(legacy.path,0o600)
    guard try a.read().tasks["test"]?.status=="waiting" else{throw DotsterError(text:"Не прочитана база Mac 1.0")}
    _=try runDotsterCLI(["task","test","Тест","waiting"],store:a)
    guard let raw=try JSONSerialization.jsonObject(with:Data(contentsOf:legacy)) as? [String:Any],
        let tasks=raw["tasks"] as? [String:Any],let row=tasks["test"] as? [String:Any],row["created"] is String else{throw DotsterError(text:"Не сохранена переносимая ISO дата")}
    for name in ["A","B"] { let dir=base.appendingPathComponent(name);var info=stat()
        guard lstat(dir.path,&info)==0,(info.st_mode&0o777)==0o700 else{throw DotsterError(text:"Права директории")}
        for f in ["state.json","state.lock"] {guard lstat(dir.appendingPathComponent(f).path,&info)==0,(info.st_mode&0o777)==0o600 else{throw DotsterError(text:"Права файла")}}
    }
    return "PASS: две пустые независимые базы; проект; создание, обновление и завершение задачи; сохранение/сброс прогресса; явные даты, подтверждённая запись без ложного heartbeat, миграция старой базы, права 700/600."
}

let studioBackground=Color(red:0.11,green:0.12,blue:0.15)
let studioSurface=Color(red:0.17,green:0.18,blue:0.22)
let studioAccent=Color(red:0.65,green:0.49,blue:0.83)
let studioWire=Color(red:0.43,green:0.78,blue:0.68)
let studioReview=Color(red:0.48,green:0.86,blue:0.76)
let studioWait=Color(red:0.84,green:0.67,blue:0.42)
let studioInk=Color(red:0.91,green:0.92,blue:0.96)
let studioGrey=Color(red:0.65,green:0.67,blue:0.73)
struct DotsterHex:Shape {
    func path(in r:CGRect)->Path {
        let points=[CGPoint(x:0.49,y:0.03),CGPoint(x:0.91,y:0.24),CGPoint(x:0.96,y:0.67),CGPoint(x:0.52,y:0.96),CGPoint(x:0.08,y:0.75),CGPoint(x:0.06,y:0.32)].map{CGPoint(x:$0.x*r.width,y:$0.y*r.height)}
        func lerp(_ a:CGPoint,_ b:CGPoint,_ f:CGFloat)->CGPoint{CGPoint(x:a.x+(b.x-a.x)*f,y:a.y+(b.y-a.y)*f)}
        var p=Path();p.move(to:lerp(points[0],points[5],0.25))
        for i in 0..<points.count{let v=points[i],n=points[(i+1)%points.count],q=points[(i+points.count-1)%points.count]
            if i>0{p.addLine(to:lerp(v,q,0.25))};p.addQuadCurve(to:lerp(v,n,0.25),control:v)}
        p.closeSubpath();return p
    }
}
struct DotsterAvatar:View {
    let size:CGFloat
    var body:some View {
        DotsterHex().fill(studioAccent).overlay(
            HStack(spacing:size*0.12){Capsule().fill(studioBackground).frame(width:size*0.096,height:size*0.14);Capsule().fill(studioBackground).frame(width:size*0.096,height:size*0.14)}
        ).frame(width:size,height:size).accessibilityLabel("Dotster")
    }
}
@MainActor final class DotsterModel:ObservableObject {
    @Published var state=DotsterState()
    @Published var error:String?
    private var store:DotsterStore?
    private var watcher:DispatchSourceFileSystemObject?
    init(store:DotsterStore? = nil){self.store=store}
    func start(){
        guard watcher==nil else{return}
        do{if store==nil{store=try DotsterStore()};reload()
            guard let store else{return}
            let fd=open(store.directory.path,O_EVTONLY)
            guard fd>=0 else{error="Локальное наблюдение недоступно; обновите вручную";return}
            let source=DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.rename,.delete],queue:.main)
            source.setEventHandler{[weak self] in self?.reload()};source.setCancelHandler{close(fd)}
            watcher=source;source.resume()
        }catch{self.error=error.localizedDescription}
    }
    func reload(){do{if let store{state=try store.read();error=nil}}catch{self.error=error.localizedDescription}}
    deinit{watcher?.cancel()}
    var tasks: [DotsterTask] {
        // Persisted timestamps have second precision. Keep simultaneous updates in a stable order.
        state.tasks.values.sorted { $0.updated == $1.updated ? $0.id < $1.id : $0.updated > $1.updated }
    }
    var active:[DotsterTask]{tasks.filter{!$0.done}}
    var history:[DotsterTask]{tasks.filter{$0.done}}
    var projects:[DotsterProject]{state.projects.values.sorted{$0.updated>$1.updated}}
}
struct DotsterCard:View {
    let task:DotsterTask
    let action:()->Void
    private var edge:Color{task.running ? studioWire:DotsterLeftKind.classify(task).accent}
    var body:some View {
        Button(action:action){
            VStack(alignment:.leading,spacing:7){
                HStack{Text(task.displayStatus).font(.system(size:10,weight:.semibold)).tracking(0.7).foregroundStyle(edge)
                    Spacer(minLength:3)
                    if let p=task.progress{Text("\(p)%").font(.system(size:18,weight:.semibold,design:.rounded)).foregroundStyle(studioInk)}
                }
                Text(task.title).font(.system(size:15,weight:.semibold,design:.rounded)).foregroundStyle(studioInk).lineLimit(2)
                if !task.detail.isEmpty{Text(task.detail).font(.system(size:11)).foregroundStyle(studioGrey).lineLimit(2)}
                if let p=task.progress{GeometryReader{g in ZStack(alignment:.leading){Capsule().fill(.white.opacity(0.08));Capsule().fill(edge.opacity(0.8)).frame(width:g.size.width*CGFloat(p)/100)}}.frame(height:3)}
                if !task.tool.isEmpty || task.etaSeconds != nil || task.scheduleDate != nil {
                    HStack{Text(task.tool.isEmpty ? "":task.tool).lineLimit(1)
                        Spacer()
                        if let when=task.scheduleDate,task.pendingSchedule{Text(when.formatted(date:.abbreviated,time:.shortened)).lineLimit(1).foregroundStyle(edge)}
                        else if let seconds=task.etaSeconds,task.running{Text("≈ \(max(1,seconds/60)) мин")}}
                    .font(.system(size:10)).foregroundStyle(studioGrey)
                }
            }.padding(12)
             .frame(maxWidth:.infinity,alignment:.leading)
             .background(task.status=="review" ? Color.clear:studioSurface,in:RoundedRectangle(cornerRadius:13))
             .background(!task.running && task.status != "review" ? edge.opacity(0.13):Color.clear,in:RoundedRectangle(cornerRadius:13))
             .overlay(RoundedRectangle(cornerRadius:13).strokeBorder(edge.opacity(task.status=="review" ? 0.9:0.42),lineWidth:1.15))
             .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel(task.title+", "+task.label)
    }
}
enum DotsterSheet:Identifiable, Equatable {
    case history,projects,project(DotsterProject),task(DotsterTask),deferred,settings,day(String)
    var id: String {
        switch self {
        case .history: return "history"
        case .projects: return "projects"
        case .deferred: return "deferred"
        case .settings: return "settings"
        case .project(let p): return "project-" + p.id
        case .task(let t): return "task-" + t.id
        case .day(let day): return "day-" + day
        }
    }
}
struct DotsterPoints:PreferenceKey {
    static var defaultValue:[String:Anchor<CGPoint>]=[:]
    static func reduce(value:inout [String:Anchor<CGPoint>],nextValue:()->[String:Anchor<CGPoint>]){
        value.merge(nextValue(),uniquingKeysWith:{_,new in new})
    }
}
struct DotsterCables:View {
    let points:[String:Anchor<CGPoint>];let tasks:[DotsterTask]
    var body:some View {
        GeometryReader{g in
            ForEach(tasks){t in
                if let origin=points[t.running ? "avatar-right":"avatar-left"],let target=points["task-"+t.id]{
                    let a=g[origin],b=g[target]
                    if b.y>8 && b.y<g.size.height-8 && (t.running ? b.x>a.x+8 : b.x<a.x-8){
                        let color=t.running ? studioWire:DotsterLeftKind.classify(t).accent
                        let mid=(a.x+b.x)/2
                        Path{p in p.move(to:a);p.addCurve(to:b,control1:CGPoint(x:mid,y:a.y),control2:CGPoint(x:mid,y:b.y))}
                            .stroke(color.opacity(t.running ? 0.8:0.5),style:StrokeStyle(lineWidth:t.running ? 2:1.4,lineCap:.round,dash:t.running ? []:[4,5]))
                        Circle().fill(color).frame(width:5,height:5).position(b)
                    }
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
enum DotsterStageMode{case main,map,calendar,today,mini}
struct DotsterStage:View {
    @ObservedObject var model:DotsterModel
    var initialMode:DotsterStageMode = .main
    @State private var mode:DotsterStageMode = .main
    @State private var mini=false
    @State private var initialized=false
    @State private var previousSize=CGSize(width:900,height:600)
    @State private var sheet:DotsterSheet?
    private func toggleMini(){
        if !mini,let window=NSApp.keyWindow{previousSize=window.contentLayoutRect.size}
        mini.toggle()
        DispatchQueue.main.async{if let w=NSApp.keyWindow{w.setContentSize(mini ? NSSize(width:235,height:245):previousSize)}}
    }
    private func sectionLabel(_ text:String)->some View {
        HStack(spacing:6){Text(text).font(.system(size:8,weight:.semibold)).tracking(0.7).foregroundStyle(studioGrey)
            Rectangle().fill(studioGrey.opacity(0.25)).frame(height:0.6)}
            .padding(.horizontal,4)
    }
    private func column(_ rows:[DotsterTask],left:Bool)->some View{
        let first=left ? rows.filter{$0.isLeftDeferred}.count:0
        let arranged=left ? rows.filter{$0.isLeftDeferred}+rows.filter{!$0.isLeftDeferred}:rows
        return ScrollView{
            VStack(spacing:8){
                if first>0{sectionLabel("ОТЛОЖЕННЫЕ")}
                ForEach(Array(arranged.enumerated()),id:\.element.id){i,t in
                    if left && i==first && i<arranged.count{sectionLabel("НУЖНО ВНИМАНИЕ")}
                    DotsterCard(task:t){sheet = .task(t)}
                        .transformAnchorPreference(key:DotsterPoints.self,value:left ? .trailing:.leading){v,a in v["task-"+t.id]=a}
                }
            }.padding(2)
        }.scrollIndicators(.visible)
    }
    private var toolbar: some View {
        let calendarOpen = mode == .calendar || mode == .today
        return HStack(spacing: 12) {
            LucideIcon.monitor.foregroundStyle(studioAccent)
                .dotsterHint("Задачи хранятся на этом Mac")
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("Dotster").font(.system(size: 13, weight: .semibold, design: .rounded))
                Circle()
                    .fill(studioAccent)
                    .frame(width: 4, height: 4)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    .accessibilityHidden(true)
                Text("Локально").font(.system(size: 10)).foregroundStyle(studioGrey)
                TimelineView(.periodic(from: Date(), by: 15)) { context in
                    let when = model.state.lastTaskWrite.flatMap(dotsterISODate)
                    let fresh = when.map { (0...120).contains(context.date.timeIntervalSince($0)) } ?? false
                    Text(when.map { (fresh ? "Свежая запись · " : "Запись · ") + $0.formatted(date: .omitted, time: .shortened) } ?? "Нет записей")
                        .font(.system(size: 10))
                        .foregroundStyle(fresh ? studioWire : studioGrey)
                        .lineLimit(1)
                        .help("Последняя подтверждённая запись задачи через CLI. Не означает постоянного подключения к ChatGPT.")
                }
                .padding(.leading, 5)
            }
            Spacer()
            HStack(spacing: 3) {
                DotsterBarButton("Календарь задач", .calendar, selected: calendarOpen && sheet == nil) {
                    mode = calendarOpen ? .main : .calendar
                }
                DotsterBarButton("Карта проектов", .network,
                                 selected: mode == .map && sheet == nil) {
                    mode = mode == .map ? .main : .map
                }
                DotsterBarButton("Список проектов", .folder, selected: sheet == .projects) { sheet = .projects }
                DotsterBarButton("Отложенные задачи", .hourglass, selected: sheet == .deferred) { sheet = .deferred }
                DotsterBarButton("История задач", .history, selected: sheet == .history) { sheet = .history }
                DotsterBarButton("Обновить данные", .refresh, style: .refresh) { model.reload() }
                DotsterBarButton("Настройки", .settings, selected: sheet == .settings) { sheet = .settings }
            }
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 8)
        .background(studioSurface)
    }

    @ViewBuilder private var dashboard: some View {
        GeometryReader{g in
            let size=max(82,min(165,g.size.width*0.21,g.size.height*0.41))
            HStack(spacing:18){
                column(model.active.filter{!$0.running},left:true).frame(maxWidth:.infinity)
                VStack(spacing:12){
                    DotsterAvatar(size:size)
                        .overlay{DotsterAvatarGesture(single:toggleMini,double:{mode = .map},hold:{mode = .calendar})}
                        .help("Клик — мини · двойной — карта · удержание — календарь")
                        .accessibilityAction{toggleMini()}
                        .accessibilityAction(named:Text("Карта проектов")){mode = .map}
                        .accessibilityAction(named:Text("Календарь")){mode = .calendar}
                        .transformAnchorPreference(key:DotsterPoints.self,value:.leading){v,a in v["avatar-left"]=a}
                        .transformAnchorPreference(key:DotsterPoints.self,value:.trailing){v,a in v["avatar-right"]=a}
                    Text(model.active.isEmpty ? "В ожидании":model.active.count>1 ? "Задач: \(model.active.count)":"В работе").font(.system(size:13,weight:.medium))
                    Text("2× · карта / удержать · календарь").font(.system(size:10)).foregroundStyle(studioGrey).multilineTextAlignment(.center)
                }.frame(width:size+28)
                column(model.active.filter{ $0.running },left:false).frame(maxWidth:.infinity)
            }.padding(.horizontal,16).frame(maxHeight:.infinity)
                .overlayPreferenceValue(DotsterPoints.self){points in DotsterCables(points:points,tasks:model.active)}
        }
        .padding(.vertical, 16)
        .background(StudioStars())
        DotsterCompletedRow(tasks: model.tasks.filter { $0.status == "complete" },
                            openTask: { sheet = .task($0) },
                            openHistory: { sheet = .history })
    }

    var body:some View {
        Group{
            if mini {
                VStack(spacing:8){
                    Button(action:toggleMini){DotsterAvatar(size:100)}.buttonStyle(.plain).help("Развернуть")
                    Text(model.active.isEmpty ? "В ожидании":model.active.count==1 ? "Одна задача":"Задач: \(model.active.count)").font(.system(size:12,weight:.semibold))
                    ForEach(Array(model.active.prefix(2))){t in
                        Text(t.title+(t.progress.map{" · \($0)%"} ?? "")).font(.system(size:10)).lineLimit(1).foregroundStyle(studioGrey)
                    }
                }.frame(minWidth:220,minHeight:215).padding(8)
            }else{
                VStack(spacing:0){
                    toolbar
                    if let error=model.error{Text(error).font(.caption).foregroundStyle(.orange).padding(6)}
                    if mode == .calendar || mode == .today {
                        DotsterCalendarView(tasks: model.tasks, close: { mode = .main },
                                            open: { sheet = .task($0) }, openDay: { sheet = .day($0) },
                                            initialTab: mode == .today ? .today : .schedule)
                    } else if mode == .map {
                        DotsterMapView(projects:model.projects,tasks:model.tasks,close:{mode = .main},open:{sheet = .project($0)})
                    } else {
                        dashboard
                    }
                }.frame(minWidth:570,minHeight:405)
            }
        }.foregroundStyle(studioInk).background(studioBackground)
            .preferredColorScheme(.dark)
            .disabled(sheet != nil)
            .allowsHitTesting(sheet == nil)
            .accessibilityHidden(sheet != nil)
            .overlay {
                if let item = sheet {
                    // The backdrop covers the entire window, including the toolbar.
                    ZStack {
                        Button { sheet = nil } label: {
                            Color.black.opacity(0.36).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .accessibilityHidden(true)
                        DotsterInspector(model: model, sheet: item, close: { sheet = nil },
                                         openTask: { sheet = .task($0) })
                            .id(item.id)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 48)
                    }
                }
            }
            .dotsterHintLayer()
            .onAppear{model.start();if !initialized{initialized=true;mode=initialMode;mini=initialMode == .mini}}
    }
}
struct DotsterInspector:View {
    @ObservedObject var model:DotsterModel;let sheet:DotsterSheet
    let close: () -> Void
    let openTask: (DotsterTask) -> Void

    var body:some View {
        let panel = RoundedRectangle(cornerRadius: 15, style: .continuous)
        VStack(alignment:.leading,spacing:12){
            HStack {
                Text(heading).font(.title2.bold())
                Spacer()
                if case .day = sheet {
                    DotsterBarButton("Закрыть список на день", .x, style: .compact, action: close)
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("Закрыть", action: close).keyboardShortcut(.cancelAction)
                }
            }
            Divider()
            inspectorContents
        }
        .padding(20)
        .frame(maxWidth: 520, maxHeight: 480, alignment: .topLeading)
        .foregroundStyle(studioInk)
        .background(studioBackground, in: panel)
        .overlay(panel.strokeBorder(studioAccent.opacity(0.3), lineWidth: 1))
        .contentShape(panel)
        .shadow(color: .black.opacity(0.25), radius: 16, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }

    @ViewBuilder private var inspectorContents: some View {
        switch sheet {
        case .day(let day):
            let rows = DotsterDates.schedule(model.tasks)[day] ?? []
            Text("Назначено · \(rows.count)").font(.caption).foregroundStyle(studioAccent)
            DotsterCalendarRows(rows: rows, scheduled: true, open: openTask)
            Text("Сохранённое расписание и последний статус.").font(.caption2).foregroundStyle(studioGrey)
        case .history:
            ScrollView { list(model.history, empty: "История пока пуста") }
        case .deferred:
            ScrollView { list(model.tasks.filter { $0.status == "deferred" }, empty: "Нет отложенных задач") }
        case .settings:
            ScrollView { DotsterSettingsView() }
        case .project(let p):
            ScrollView { projectDetail(model.state.projects[p.id] ?? p) }
        case .projects:
            ScrollView {
                if model.projects.isEmpty { Text("Пока нет проектов").foregroundStyle(studioGrey) }
                ForEach(model.projects) { projectDetail($0) }
            }
        case .task(let t):
            ScrollView { detail(model.state.tasks[t.id] ?? t) }
        }
    }

    private var heading: String {
        switch sheet {
        case .history: return "История"
        case .projects: return "Проекты"
        case .deferred: return "Отложенные задачи"
        case .settings: return "Настройки"
        case .project: return "Проект"
        case .task: return "Задача"
        case .day(let day): return day
        }
    }
    private func projectDetail(_ p:DotsterProject)->some View {
        VStack(alignment:.leading,spacing:8){
            Text(p.title).font(.headline)
            if !p.detail.isEmpty{Text(p.detail).foregroundStyle(studioGrey).textSelection(.enabled)}
            ForEach(model.tasks.filter{$0.project==p.id}){t in Text(t.label+" · "+t.title).font(.caption)}
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(studioSurface,in:RoundedRectangle(cornerRadius:12))
    }
    @ViewBuilder private func list(_ rows:[DotsterTask],empty:String)->some View {
        if rows.isEmpty{Text(empty).foregroundStyle(studioGrey)}
        ForEach(rows){t in detail(t).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(studioSurface,in:RoundedRectangle(cornerRadius:10))}
    }
    private func detail(_ t:DotsterTask)->some View{
        VStack(alignment:.leading,spacing:8){
            Text(t.title).font(.headline).textSelection(.enabled)
            Text(t.label+(t.progress.map{" · \($0)%"} ?? " · процент неизвестен")).foregroundStyle(studioGrey)
            if let date=t.scheduleDate{Text("Назначено: "+date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(studioAccent);if let name=t.scheduleTitle{Text(name).font(.caption)}}
            if !t.detail.isEmpty{Text(t.detail).textSelection(.enabled)}
            if !t.tool.isEmpty{Text("Инструмент, указанный исполнителем: "+t.tool).font(.caption).foregroundStyle(studioGrey)}
            if let resume=t.resume,!resume.isEmpty{Text("Продолжение").font(.caption.bold());Text(resume).textSelection(.enabled)}
            Text(t.updated.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(studioGrey)
        }
    }
}
struct DotsterApp:App {
    @StateObject private var model=DotsterModel()
    var body:some Scene {
        WindowGroup("Dotster"){DotsterStage(model:model)}
            .defaultSize(width:900,height:600)
            .windowResizability(.contentMinSize)
    }
}
@main struct DotsterEntry {
    @MainActor static func main(){
        umask(0o077)
        let args=Array(CommandLine.arguments.dropFirst())
        if args.first=="--cli"{
            do{
                let words=Array(args.dropFirst())
                if words.isEmpty || words==["help"] || words==["--help"]{print(cliHelp)}
                else if words == ["self-test"] {
                    if Bundle.main.bundleURL.pathExtension == "app" { try LucideIcon.checkResources() }
                    print(try dotsterSelfTest())
                }
                else{print(try runDotsterCLI(words,store:DotsterStore()))}
            }catch{fputs("Ошибка: "+error.localizedDescription+"\n",stderr);exit(1)}
        }else{
            #if QA
            if args.first=="--qa-render",args.count==7{
                do{
                    let out=URL(fileURLWithPath:args[1]),w=CGFloat(Double(args[2])!),h=CGFloat(Double(args[3])!)
                    let dir=URL(fileURLWithPath:args[4],isDirectory:true)
                    let store=try DotsterStore(directory:dir)
                    if args[5]=="fixture"{
                        _=try runDotsterCLI(["project","fixture","Тестовый проект","--detail","Нейтральный пример"],store:store)
                        _=try runDotsterCLI(["task","fixture-run","Проверить исходники","running","--progress","40","--project","fixture"],store:store)
                        let t=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
                        _=try runDotsterCLI(["task","fixture-plan","Подготовить материал","waiting","--scheduled-at",t,"--schedule-title","Подготовить материал"],store:store)
                        _=try runDotsterCLI(["task","fixture-wait","Ждём ответ","waiting"],store:store)
                        _=try runDotsterCLI(["task","fixture-review","Проверка результата","review"],store:store)
                        _=try runDotsterCLI(["task","fixture-error","Ошибка инструмента","failed"],store:store)
                    }
                    let model=DotsterModel(store:store);model.reload()
                    let suite="org.dotster.qa."+UUID().uuidString,d=UserDefaults(suiteName:suite)!
                    defer{d.removePersistentDomain(forName:suite)}
                    d.set(false,forKey:"dotsterStarMotion")
                    let app=NSApplication.shared;app.setActivationPolicy(.accessory);app.finishLaunching()
                    let mode:DotsterStageMode=args[6]=="calendar" ? .calendar:args[6]=="map" ? .map:args[6]=="mini" ? .mini:args[6]=="today" ? .today:.main
                    let view=NSHostingView(rootView:DotsterStage(model:model,initialMode:mode).frame(width:w,height:h).defaultAppStorage(d))
                    let window=NSWindow(contentRect:NSRect(x:40,y:40,width:w,height:h),styleMask:[.borderless],backing:.buffered,defer:false)
                    window.isReleasedWhenClosed=false;window.alphaValue=0.03;window.contentView=view;window.orderFrontRegardless()
                    view.layoutSubtreeIfNeeded();RunLoop.current.run(until:Date().addingTimeInterval(0.65))
                    guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{throw DotsterError(text:"Native capture failed")}
                    view.cacheDisplay(in:view.bounds,to:rep)
                    guard let bytes=rep.representation(using:.png,properties:[:]) else{throw DotsterError(text:"PNG encoding failed")}
                    try bytes.write(to:out);window.orderOut(nil);window.close()
                    print("PASS native UI",args[5],args[6],w,h)
                }catch{fputs(error.localizedDescription+"\n",stderr);exit(1)}
                return
            }
            #endif
            DotsterApp.main()
        }
    }
}
