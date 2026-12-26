//! Native macOS notification for "update installed, reboot needed".
//! Same category, titles, body and action as app/UpdateNotifier.swift.
//! One action shows as a visible "Reboot Now" button on the notification
//! (macOS hides two or more actions under "Options"); closing the notice means
//! "do it later".  Replaces the old blocking popup.

use std::cell::RefCell;

use block2::RcBlock;
use objc2::rc::{autoreleasepool, Retained};
use objc2::runtime::{Bool, ProtocolObject};
use objc2::{define_class, msg_send, ClassType};
use objc2_foundation::{NSArray, NSDate, NSError, NSObject, NSObjectProtocol, NSRunLoop, NSSet, NSString};
use objc2_user_notifications::{
    UNAuthorizationOptions, UNMutableNotificationContent, UNNotification, UNNotificationAction,
    UNNotificationActionOptions, UNNotificationCategory, UNNotificationCategoryOptions,
    UNNotificationPresentationOptions, UNNotificationRequest, UNNotificationResponse,
    UNNotificationSound, UNUserNotificationCenter, UNUserNotificationCenterDelegate,
};

use crate::store;
use crate::update;

pub const CATEGORY_ID: &str = "HORIDRIVER_UPDATE_RESTART";
pub const RESTART_ACTION_ID: &str = "HORIDRIVER_RESTART_NOW";
pub const DO_IT_LATER_ACTION_ID: &str = "HORIDRIVER_DO_IT_LATER";
pub const REQUEST_ID_PREFIX: &str = "horidriver-update-restart";
pub const THREAD_ID: &str = "horidriver-update";
pub const TITLE: &str = "Update installed";
pub const RESTART_TITLE: &str = "Reboot Now";
/// Apple's action identifier when the notification body is clicked.
pub const OPENED_ACTION_ID: &str = "com.apple.UNNotificationDefaultActionIdentifier";
/// Apple's action identifier when the notification is dismissed.
pub const DISMISSED_ACTION_ID: &str = "com.apple.UNNotificationDismissActionIdentifier";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RestartChoice {
    RestartNow,
    DoItLater,
    Dismissed,
    Opened,
    Unknown,
}

pub fn body(version: &str) -> String {
    format!("HORIDriver Tool {} is installed. Reboot now, or close this notice to do it later.", version)
}

/// Map a notification action identifier to what the worker should do.
/// Only the explicit "Reboot Now" action restarts the Mac.
pub fn restart_choice(action_identifier: &str) -> RestartChoice {
    match action_identifier {
        RESTART_ACTION_ID => RestartChoice::RestartNow,
        DO_IT_LATER_ACTION_ID => RestartChoice::DoItLater,
        OPENED_ACTION_ID => RestartChoice::Opened,
        DISMISSED_ACTION_ID => RestartChoice::Dismissed,
        _ => RestartChoice::Unknown,
    }
}

fn handle_choice(choice: RestartChoice) {
    let pending_version = || {
        update::load_state()
            .installed_version
            .unwrap_or_else(|| "update".to_string())
    };
    match choice {
        RestartChoice::RestartNow => {
            store::agent_log("Reboot now chosen from update notification");
            std::thread::spawn(|| update::restart_now());
        }
        RestartChoice::DoItLater => {
            store::agent_log(&format!(
                "Restart postponed by user after installing {}",
                pending_version()
            ));
        }
        RestartChoice::Dismissed => {
            store::agent_log(&format!(
                "Update notification dismissed; restart postponed after installing {}",
                pending_version()
            ));
        }
        RestartChoice::Opened => {
            store::agent_log(&format!(
                "Update notification opened without choosing Reboot Now; restart postponed after installing {}",
                pending_version()
            ));
        }
        RestartChoice::Unknown => {
            store::agent_log("Update notification returned an unknown action; restart postponed");
        }
    }
}

define_class!(
    #[unsafe(super(NSObject))]
    struct NotificationDelegate;

    // SAFETY: `NSObjectProtocol` has no safety requirements.
    unsafe impl NSObjectProtocol for NotificationDelegate {}

    // SAFETY: the method signatures match `UNUserNotificationCenterDelegate`.
    unsafe impl UNUserNotificationCenterDelegate for NotificationDelegate {
        #[unsafe(method(userNotificationCenter:willPresentNotification:withCompletionHandler:))]
        fn will_present(
            &self,
            _center: &UNUserNotificationCenter,
            _notification: &UNNotification,
            completion_handler: &block2::DynBlock<dyn Fn(UNNotificationPresentationOptions)>,
        ) {
            // Show the banner and play the sound even while HORIDriver Tool is open.
            completion_handler.call((
                UNNotificationPresentationOptions::Banner
                    | UNNotificationPresentationOptions::List
                    | UNNotificationPresentationOptions::Sound,
            ));
        }

        #[unsafe(method(userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:))]
        fn did_receive(
            &self,
            _center: &UNUserNotificationCenter,
            response: &UNNotificationResponse,
            completion_handler: &block2::DynBlock<dyn Fn()>,
        ) {
            handle_choice(restart_choice(&response.actionIdentifier().to_string()));
            completion_handler.call(());
        }
    }
);

thread_local! {
    /// UNUserNotificationCenter keeps only a weak reference to its delegate,
    /// so the worker must keep the delegate alive on the main thread.
    static DELEGATE: RefCell<Option<Retained<NotificationDelegate>>> = const { RefCell::new(None) };
}

fn configure_categories(center: &UNUserNotificationCenter) {
    // One action: macOS shows a single action as a visible button on the
    // notification.  Adding "Do it later" would push both actions into the
    // hidden "Options" menu; closing the notification means "do it later".
    let restart = UNNotificationAction::actionWithIdentifier_title_options(
        &NSString::from_str(RESTART_ACTION_ID),
        &NSString::from_str(RESTART_TITLE),
        UNNotificationActionOptions::empty(),
    );
    let actions = NSArray::from_slice(&[&*restart]);
    let intents: Retained<NSArray<NSString>> = NSArray::from_slice(&[]);
    let category = UNNotificationCategory::categoryWithIdentifier_actions_intentIdentifiers_options(
        &NSString::from_str(CATEGORY_ID),
        &actions,
        &intents,
        UNNotificationCategoryOptions::CustomDismissAction,
    );
    let categories = NSSet::from_slice(&[&*category]);
    center.setNotificationCategories(&categories);
}

/// Prepare the background worker to post update notifications and receive the
/// chosen action from the notification.
pub fn setup() {
    // UNUserNotificationCenter crashes in an unbundled binary.
    if objc2_foundation::NSBundle::mainBundle().bundleIdentifier().is_none() {
        store::agent_log("Update notification setup skipped: no app bundle identifier");
        return;
    }
    let center = UNUserNotificationCenter::currentNotificationCenter();
    configure_categories(&center);
    DELEGATE.with(|slot| {
        let mut slot = slot.borrow_mut();
        if slot.is_none() {
            let delegate: Retained<NotificationDelegate> =
                unsafe { msg_send![NotificationDelegate::class(), new] };
            *slot = Some(delegate);
        }
        if let Some(delegate) = slot.as_ref() {
            center.setDelegate(Some(ProtocolObject::from_ref(&**delegate)));
        }
    });
}

/// Post the restart notice.  No dialog is shown; the user chooses in the
/// notification, or ignores it and restarts later.  The first call asks macOS
/// for notification permission; later calls use the saved answer.
pub fn notify_update_installed(version: &str) {
    if objc2_foundation::NSBundle::mainBundle().bundleIdentifier().is_none() {
        store::agent_log("Update notification skipped: no app bundle identifier");
        return;
    }
    let center = UNUserNotificationCenter::currentNotificationCenter();
    configure_categories(&center);
    let center_for_auth = center.clone();
    let version = version.to_string();
    let auth_block = RcBlock::new(move |granted: Bool, error: *mut NSError| {
        if !error.is_null() {
            let message = unsafe { (*error).localizedDescription() };
            store::agent_log(&format!("Update notification permission error: {}", message));
            return;
        }
        if !granted.as_bool() {
            store::agent_log("Update notification not shown: notifications are not allowed in System Settings");
            return;
        }
        add_update_notification(&center_for_auth, &version);
    });
    center.requestAuthorizationWithOptions_completionHandler(
        UNAuthorizationOptions::Alert | UNAuthorizationOptions::Sound,
        &auth_block,
    );
}

fn add_update_notification(center: &UNUserNotificationCenter, version: &str) {
    let content = UNMutableNotificationContent::new();
    content.setTitle(&NSString::from_str(TITLE));
    content.setBody(&NSString::from_str(&body(version)));
    let sound = UNNotificationSound::defaultSound();
    content.setSound(Some(&sound));
    content.setCategoryIdentifier(&NSString::from_str(CATEGORY_ID));
    content.setThreadIdentifier(&NSString::from_str(THREAD_ID));
    let identifier = format!("{}-{}", REQUEST_ID_PREFIX, version);
    let request = UNNotificationRequest::requestWithIdentifier_content_trigger(
        &NSString::from_str(&identifier),
        &content,
        None,
    );
    let version_done = version.to_string();
    let add_block = RcBlock::new(move |error: *mut NSError| {
        if error.is_null() {
            store::agent_log(&format!("Update notification posted for {}", version_done));
        } else {
            let message = unsafe { (*error).localizedDescription() };
            store::agent_log(&format!("Could not show update notification: {}", message));
        }
    });
    center.addNotificationRequest_withCompletionHandler(&request, Some(&add_block));
}

/// Run the main run loop for a short time so macOS can deliver notification
/// action clicks (Reboot Now / dismiss) to the delegate.  Used instead of
/// `sleep` in the background worker's two-second loop.
pub fn pump_run_loop(seconds: f64) {
    autoreleasepool(|_pool| {
        let run_loop = NSRunLoop::currentRunLoop();
        let date = NSDate::dateWithTimeIntervalSinceNow(seconds);
        run_loop.runUntilDate(&date);
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn restart_choice_maps_notification_actions() {
        assert_eq!(restart_choice(RESTART_ACTION_ID), RestartChoice::RestartNow);
        assert_eq!(restart_choice(DO_IT_LATER_ACTION_ID), RestartChoice::DoItLater);
        assert_eq!(restart_choice(OPENED_ACTION_ID), RestartChoice::Opened);
        assert_eq!(restart_choice(DISMISSED_ACTION_ID), RestartChoice::Dismissed);
        assert_eq!(restart_choice("something-else"), RestartChoice::Unknown);
    }

    #[test]
    fn update_notification_copy_is_clear() {
        assert_eq!(CATEGORY_ID, "HORIDRIVER_UPDATE_RESTART");
        assert_eq!(RESTART_ACTION_ID, "HORIDRIVER_RESTART_NOW");
        assert_eq!(DO_IT_LATER_ACTION_ID, "HORIDRIVER_DO_IT_LATER");
        assert_eq!(TITLE, "Update installed");
        assert_eq!(RESTART_TITLE, "Reboot Now");
        assert_eq!(
            body("1.2.3"),
            "HORIDriver Tool 1.2.3 is installed. Reboot now, or close this notice to do it later."
        );
    }
}
