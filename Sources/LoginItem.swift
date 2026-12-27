import Foundation
import ServiceManagement
import CoreServices

// Service Management is authoritative for approval. An app added through
// Open at Login can also have a user-list entry that mainApp doesn't report.
enum LoginState:Equatable {
    case off, on, approval, broken

    init(status:SMAppService.Status, current:Bool, broken:Bool) {
        if status == .requiresApproval { self = .approval }
        else if current { self = .on }
        else if broken { self = .broken }
        else { self = status == .enabled ? .on:.off }
    }

    static func canUseList(after error:NSError,status:SMAppService.Status)->Bool {
        // Some ad hoc builds fail the mainApp URL lookup with EPERM.
        // Never use this path for refusal, invalid signature or approval errors.
        (status == .notRegistered || status == .notFound) &&
            (error.domain == NSPOSIXErrorDomain || error.domain == SMAppServiceErrorDomain) &&
            error.code == Int(EPERM)
    }

    static func ownsBrokenItem(id:UInt32, name:String, resolved:URL?,
                               savedID:UInt32?, savedPath:String?, app:URL)->Bool {
        resolved==nil && savedID==id && savedPath==app.path &&
            name==app.deletingPathExtension().lastPathComponent
    }

    // A denied or temporarily unavailable lookup is not evidence of deletion.
    static func missingTarget(_ error:NSError?)->Bool {
        guard let error else { return false }
        switch error.domain {
        case NSPOSIXErrorDomain: return error.code == Int(ENOENT)
        case NSOSStatusErrorDomain: return error.code == Int(fnfErr)
        case NSCocoaErrorDomain: return error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError
        default: return false
        }
    }
}

enum LoginItem {
    private static let service=SMAppService.mainApp
    private static let app=Bundle.main.bundleURL.resolvingSymlinksInPath()
    private static let recordKey="loginItemIdentity"
    private static var pendingCheck:DispatchWorkItem?

    // Record ownership only, never a desired on/off preference. An absent
    // item must stay absent, including after an update or a change in Settings.
    private static func remember(_ list:LoginList) {
        let prefs=UserDefaults.standard
        let record=prefs.dictionary(forKey:recordKey)
        if let id=list.currentID {
            if record?["id"] as? UInt32 != id || record?["path"] as? String != app.path {
                prefs.set(["id":id,"path":app.path],forKey:recordKey)
            }
        } else if !list.unresolved && record?["path"] as? String == app.path {
            prefs.removeObject(forKey:recordKey)
        }
    }

    private static func snapshot()->LoginList? {
        LoginList(app:app,record:UserDefaults.standard.dictionary(forKey:recordKey))
    }

    static var state:LoginState {
        let list=snapshot()
        return LoginState(status:service.status,current:list?.currentID != nil,broken:list?.broken==true)
    }

    static func reconcile(onError:@escaping (Error)->Void) throws {
        guard let list=snapshot(),service.status != .requiresApproval else { return }
        if list.broken && list.currentID==nil {
            // A replacement at the same path invalidated our own bookmark.
            try list.rebind(to:app)
            checkLater(true,userInitiated:false,onError:onError)
        } else {
            remember(list)
        }
    }

    static func setEnabled(_ enabled:Bool, onError:@escaping (Error)->Void) throws {
        pendingCheck?.cancel()
        pendingCheck=nil
        let status=service.status
        guard status != .requiresApproval else { SMAppService.openSystemSettingsLoginItems();return }
        let list=snapshot()
        if enabled {
            if list?.broken==true && list?.currentID==nil {
                try list?.rebind(to:app)
            } else if status != .enabled && list?.currentID==nil {
                do { try service.register() }
                catch {
                    if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems();return }
                    guard let list,LoginState.canUseList(after:error as NSError,status:service.status) else { throw error }
                    try list.insert(app)
                }
            }
        } else if status == .enabled {
            try service.unregister()
        } else {
            try list?.removeCurrent()
        }
        checkLater(enabled,userInitiated:true,onError:onError)
    }

    private static func checkLater(_ enabled:Bool,userInitiated:Bool,onError:@escaping (Error)->Void) {
        // Service Management can return before the list publishes its new
        // bookmark. Read once after propagation, never poll or block AppKit.
        let check=DispatchWorkItem {
            pendingCheck=nil
            do { try verify(enabled,userInitiated:userInitiated) } catch { onError(error) }
        }
        pendingCheck=check
        DispatchQueue.main.asyncAfter(deadline:.now()+0.75,execute:check)
    }

    private static func verify(_ enabled:Bool,userInitiated:Bool) throws {
        let list=snapshot()
        let actual=LoginState(status:service.status,current:list?.currentID != nil,broken:list?.broken==true)
        if actual == .approval {
            if userInitiated { SMAppService.openSystemSettingsLoginItems() }
            return
        }
        guard actual == (enabled ? .on:.off) else { throw LoginFailure.unconfirmed }
        if let list,!enabled || list.currentID != nil { remember(list) }
    }
}

private enum LoginFailure:LocalizedError {
    case unconfirmed
    var errorDescription:String? {
        "Usagi couldn’t verify the change. Check Open at Login in System Settings → General → Login Items & Extensions."
    }
}

// Compatibility with user-added login items and ad hoc installs. Keep the
// deprecated Shared File List API here. Never resolve via UI or mount volumes.
private struct LoginList {
    let list:LSSharedFileList
    private var current=[LSSharedFileListItem]()
    private var stale:LSSharedFileListItem?
    private(set) var unresolved=false
    var currentID:UInt32? { current.first.map { LSSharedFileListItemGetID($0) } }
    var broken:Bool { stale != nil }

    init?(app:URL,record:[String:Any]?) {
        guard let list=LSSharedFileListCreate(nil,kLSSharedFileListSessionLoginItems.takeUnretainedValue(),nil)?.takeRetainedValue(),
              let items=LSSharedFileListCopySnapshot(list,nil)?.takeRetainedValue() as? [LSSharedFileListItem] else { return nil }
        self.list=list
        let flags=UInt32(kLSSharedFileListNoUserInteraction | kLSSharedFileListDoNotMountVolumes)
        for item in items {
            var failure:Unmanaged<CFError>?
            let url=LSSharedFileListItemCopyResolvedURL(item,flags,&failure)?.takeRetainedValue() as URL?
            let error=failure.map { retained -> NSError in
                let value=retained.takeRetainedValue()
                return NSError(domain:CFErrorGetDomain(value) as String,code:CFErrorGetCode(value),userInfo:nil)
            }
            if let url,url.isFileURL,url.resolvingSymlinksInPath().path==app.path {
                current.append(item)
            } else if url==nil,LoginState.ownsBrokenItem(id:LSSharedFileListItemGetID(item),
                name:LSSharedFileListItemCopyDisplayName(item).takeRetainedValue() as String,resolved:url,
                savedID:record?["id"] as? UInt32,savedPath:record?["path"] as? String,app:app) {
                unresolved=true
                if LoginState.missingTarget(error) { stale=item }
            }
        }
    }

    func insert(_ app:URL) throws {
        guard LSSharedFileListInsertItemURL(list,kLSSharedFileListItemLast.takeUnretainedValue(),
                                           nil,nil,app as CFURL,nil,nil) != nil else { throw LoginFailure.unconfirmed }
    }
    func removeCurrent() throws {
        for item in current {
            guard LSSharedFileListItemRemove(list,item)==noErr else { throw LoginFailure.unconfirmed }
        }
    }
    func rebind(to app:URL) throws {
        guard let stale,LSSharedFileListItemRemove(list,stale)==noErr else { throw LoginFailure.unconfirmed }
        try insert(app)
    }
}
