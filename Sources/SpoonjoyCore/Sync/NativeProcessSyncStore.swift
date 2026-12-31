import Foundation
import Synchronization

/// The one sync store for an app directory in this process.
///
/// The app scene, every App Intent and every App Entity query share it. A `FileBackedNativeSyncStore` reads its file
/// once and then writes its whole in-memory copy, so two instances on one file overwrite each other's queue: an edit
/// queued by Siri would be dropped by the app's next save, or the reverse. App Intents run in the app's own process
/// (the app has no intents extension), so one instance per process is enough.
public enum NativeProcessSyncStore {
    public static let syncStoreFileName = "native-sync-store.json"
    public static let stagedMediaDirectoryName = "native-staged-media"

    /// Who this device was told to forget, for every window of the app: they all save to the shared store.
    public static let forgottenPeople = NativeForgottenPeople()

    private static let stores = Mutex<[String: FileBackedNativeSyncStore]>([:])

    /// The shared store for `appDirectory`. It opens its file when it is first used, and tries again on the next use while
    /// the file can't be read.
    public static func shared(appDirectory: URL) -> any NativeSyncStore {
        let fileURL = appDirectory.appendingPathComponent(syncStoreFileName)
        let key = fileURL.standardizedFileURL.path
        return stores.withLock { stores in
            if let store = stores[key] {
                return store
            }
            let store = FileBackedNativeSyncStore(
                openingOnUse: fileURL,
                mediaResolver: stagedMediaDirectory(appDirectory: appDirectory)
            )
            stores[key] = store
            return store
        }
    }

    /// Where queued photos wait for upload, next to the sync store.
    public static func stagedMediaDirectory(appDirectory: URL) -> NativeStagedMediaDirectory {
        NativeStagedMediaDirectory(
            directoryURL: appDirectory.appendingPathComponent(stagedMediaDirectoryName, isDirectory: true)
        )
    }
}
