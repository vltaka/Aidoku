//
//  UIImage.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 6/13/22.
//

import Photos
import UIKit

extension UIImage {
    @MainActor
    func saveToAlbum(_ name: String? = nil, viewController: UIViewController) async {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await withCheckedContinuation { continuation in
                PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                    continuation.resume(returning: status)
                }
            }
        }
        guard status == .authorized || status == .limited else {
            let alertController = confirmAction(
                title: NSLocalizedString("ENABLE_PERMISSION"),
                message: NSLocalizedString("PHOTOS_ACCESS_DENIED_TEXT"),
                continueActionName: NSLocalizedString("SETTINGS")
            ) {
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(settings)
                }
            }
            viewController.present(alertController, animated: true)
            return
        }

        let albumName =
            name ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? "Aidoku"
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", albumName)
        let album = PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .any, options: options
        ).firstObject

        PHPhotoLibrary.shared().performChanges {
            let request = PHAssetChangeRequest.creationRequestForAsset(from: self)
            guard let placeholder = request.placeholderForCreatedAsset else { return }
            let albumChangeRequest: PHAssetCollectionChangeRequest?
            if let album {
                albumChangeRequest = PHAssetCollectionChangeRequest(for: album)
            } else {
                albumChangeRequest = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName)
            }
            albumChangeRequest?.addAssets([placeholder] as NSFastEnumeration)
        } completionHandler: { success, error in
            guard !success else { return }
            LogManager.logger.error("Failed to save image to album \(albumName): \(error?.localizedDescription ?? "unknown error")")
        }
    }
}

@MainActor
private func confirmAction(
    title: String? = nil,
    message: String? = nil,
    actions: [UIAlertAction] = [],
    continueActionName: String = NSLocalizedString("CONTINUE"),
    destructive: Bool = true,
    proceed: @escaping () -> Void
) -> UIAlertController {
    let alertView = UIAlertController(
        title: title,
        message: message,
        preferredStyle: UIDevice.current.userInterfaceIdiom == .pad ? .alert : .actionSheet
    )

    for action in actions {
        alertView.addAction(action)
    }
    let action = UIAlertAction(
        title: continueActionName,
        style: destructive ? .destructive : .default
    ) { _ in
        proceed()
    }
    alertView.addAction(action)

    alertView.addAction(UIAlertAction(title: NSLocalizedString("CANCEL"), style: .cancel))

    return alertView
}

