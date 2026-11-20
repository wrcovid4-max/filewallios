import Foundation

/// Firebase project values for the shared FileWall backend ("filewall-21cb8").
///
/// These are the same client-side identifiers the Android app ships in
/// `res/values/firebase.xml`. They are public by design (they identify the project;
/// Firestore/Storage security rules + Firebase Auth are what protect the data).
/// Both platforms MUST point at the same project so a Google account resolves to
/// the same Firebase `uid` everywhere — that uid is the partition key.
enum FirebaseConfig {
    static let apiKey = "AIzaSyCt7BSnXIof8qTFz3UmKDO0gYMlHK8FH90"
    static let projectID = "filewall-21cb8"
    static let storageBucket = "filewall-21cb8.firebasestorage.app"

    static var isConfigured: Bool {
        !apiKey.isEmpty && !projectID.isEmpty && !storageBucket.isEmpty
    }
}
