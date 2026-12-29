//! "May I charge this bill?", asked through the server by a phone that is out
//! of the shop's network (phase A5c). The main device decides and the server
//! only carries; the rules are `madar_hub_run::far`'s.
//!
//! - The phone's half is [`ThroughServer`], made for one press of Charge.
//! - The main device's half is one request the server holds until somebody
//!   asks ([`MadarCore::hub_look_at_questions`]). It is a question, not work to
//!   be sent: every act still leaves through the pump.
//! - **Neither exists where the branch has no hub**, and no request is held in
//!   a shop with no phone on its list.

use std::future::Future;
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, Ordering::SeqCst};
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use madar_hub::cloud::{
    FarAnswer, HubQuestion, QuestionHeard, QuestionState, QuestionsAnswer, WithdrawQuestion,
    QUESTION_WAIT_MS, VERSION,
};
use madar_hub::{BillId, RequestId, Standing};
use madar_hub_run::far::{Answering, Far};
use madar_hub_run::post::{Failed, Then};
use madar_hub_run::Shared;
use tokio::sync::watch;

use crate::hub_send::read;
use crate::{changes, net, MadarCore};

/// Between two tries of the same question.
const AGAIN: Duration = Duration::from_millis(300);
/// Between two of the main device's requests, when the server had nothing to
/// say and did not hold the last one.
const PAUSE: Duration = Duration::from_secs(1);

/// The questions of this device, and its answers when it is the main one.
#[derive(Default)]
pub(crate) struct Questions {
    /// The bill on a Charge sheet here that is being asked for.
    now: Mutex<Option<Asked>>,
    answering: Mutex<Answering>,
    /// A request is with the server, or about to be.
    holding: AtomicBool,
}

struct Asked {
    bill: BillId,
    /// The person left the sheet.
    left: watch::Sender<bool>,
    /// The server has the question.
    far: bool,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Questions {
    /// The hub stopped here.
    pub(crate) fn stop(&self) {
        if let Some(asked) = lock(&self.now).take() {
            asked.left.send_replace(true);
        }
        *lock(&self.answering) = Answering::default();
    }

    /// Nobody waits for `bill` any more.
    pub(crate) fn leave(&self, bill: &BillId) {
        if let Some(asked) = lock(&self.now).as_ref().filter(|a| a.bill == *bill) {
            asked.left.send_replace(true);
        }
    }

    /// `bill` is being asked for through the server right now.
    pub(crate) fn is_asking(&self, bill: &BillId) -> bool {
        lock(&self.now)
            .as_ref()
            .is_some_and(|a| a.far && a.bill == *bill)
    }
}

/// Carries one press's question to the server, for as long as it lives.
pub(crate) struct ThroughServer<'a> {
    core: &'a MadarCore,
    left: watch::Receiver<bool>,
}

impl<'a> ThroughServer<'a> {
    pub(crate) fn new(core: &'a MadarCore, bill: &BillId) -> ThroughServer<'a> {
        let (left, hears) = watch::channel(false);
        let asked = Asked {
            bill: bill.clone(),
            left,
            far: false,
        };
        // One at a time: whoever asked before has left.
        if let Some(before) = lock(&core.hub_questions_asked().now).replace(asked) {
            before.left.send_replace(true);
        }
        ThroughServer { core, left: hears }
    }

    /// For a question nobody pressed for: `None` while another is on its way.
    fn behind(core: &'a MadarCore, bill: &BillId) -> Option<ThroughServer<'a>> {
        let mut now = lock(&core.hub_questions_asked().now);
        if now.is_some() {
            return None;
        }
        let (left, hears) = watch::channel(false);
        *now = Some(Asked {
            bill: bill.clone(),
            left,
            far: false,
        });
        Some(ThroughServer { core, left: hears })
    }

    async fn carry(&self, question: HubQuestion) -> Option<FarAnswer> {
        if let Some(asked) = lock(&self.core.hub_questions_asked().now).as_mut() {
            if self.left.same_channel(&asked.left.subscribe()) {
                asked.far = true;
            }
        }
        // The sheet says so.
        self.core.store.emit_changes([changes::OPEN_TICKETS]);
        let most = Duration::from_millis(u64::try_from(QUESTION_WAIT_MS).unwrap_or(0));
        let heard = tokio::select! {
            heard = tokio::time::timeout(most, self.core.hub_ask_server(&question)) => heard.ok().flatten(),
            () = left(self.left.clone()) => None,
        };
        if *self.left.borrow() {
            self.core.hub_withdraw(question.request);
            return None;
        }
        heard
    }
}

/// Ends when nobody waits any more.
async fn left(mut hears: watch::Receiver<bool>) {
    while !*hears.borrow_and_update() {
        if hears.changed().await.is_err() {
            return;
        }
    }
}

impl Far for ThroughServer<'_> {
    fn ask(
        &self,
        question: HubQuestion,
    ) -> Pin<Box<dyn Future<Output = Option<FarAnswer>> + Send + '_>> {
        Box::pin(self.carry(question))
    }
}

impl Drop for ThroughServer<'_> {
    fn drop(&mut self) {
        let mut now = lock(&self.core.hub_questions_asked().now);
        // Unless a newer one took its place.
        let mine = now
            .as_ref()
            .is_some_and(|a| self.left.same_channel(&a.left.subscribe()));
        if mine {
            now.take();
        }
    }
}

impl MadarCore {
    /// The same question until the server says how it ended. `None`: nobody
    /// answered in time, or nobody ever will.
    async fn hub_ask_server(&self, question: &HubQuestion) -> Option<FarAnswer> {
        loop {
            let said = self
                .hub_says_as_device("/devices/me/hub-ask", question)
                .await
                .and_then(|text| read::<QuestionHeard>(&text));
            match said {
                Ok(heard) => match heard.state {
                    QuestionState::Answered => return heard.answer,
                    QuestionState::Late => return None,
                    QuestionState::Waiting => {}
                },
                Err(Failed::NoCredential) => return None,
                // It will not take this one, now or in a moment.
                Err(Failed::Status { status, .. })
                    if (400..500).contains(&status) && status != 408 && status != 429 =>
                {
                    return None;
                }
                Err(_) => {}
            }
            tokio::time::sleep(AGAIN).await;
        }
    }

    /// Tell the server that nobody waits for this one: an answer that comes now
    /// is given to nobody. Lost, the question ends by itself within seconds.
    fn hub_withdraw(&self, request: RequestId) {
        let (Some(core), Ok(handle)) = (self.me.upgrade(), tokio::runtime::Handle::try_current())
        else {
            return;
        };
        handle.spawn(async move {
            let gone = WithdrawQuestion {
                v: VERSION,
                request,
            };
            let _ = core
                .hub_says_as_device("/devices/me/hub-ask/withdraw", &gone)
                .await;
        });
    }

    /// A bill on a Charge sheet here, held through the server, is asked for
    /// again before its time runs out. Called as time passes.
    pub(crate) fn hub_look_at_yes(&self, hub: &Shared) {
        if self.scheduler.manual.load(SeqCst) || hub.with(|r| r.asks_again().is_empty()) {
            return;
        }
        let (Some(core), Ok(handle)) = (self.me.upgrade(), tokio::runtime::Handle::try_current())
        else {
            return;
        };
        handle.spawn(async move { core.hub_ask_again().await });
    }

    /// One try for each such bill. No answer changes nothing.
    pub(crate) async fn hub_ask_again(&self) {
        let Some(hub) = self.hub_running() else {
            return;
        };
        for bill in hub.with(|r| r.asks_again()) {
            let Some(who) = self.hub_asker(&hub, false) else {
                return;
            };
            let Some(far) = ThroughServer::behind(self, &bill) else {
                return;
            };
            let request = RequestId::new(uuid::Uuid::new_v4().to_string());
            hub.ask_again(&who, &bill, &request, &far).await;
            drop(far);
            self.hub_hear();
            self.store.emit_changes([changes::OPEN_TICKETS]);
        }
    }

    // ── The main device ─────────────────────────────────────────────────────

    /// Hold a request with the server while this is the main device of a shop
    /// that has phones. Called as time passes.
    pub(crate) fn hub_look_at_questions(&self, hub: &Shared) {
        let asked = self.hub_questions_asked();
        if self.scheduler.manual.load(SeqCst)
            || asked.holding.load(SeqCst)
            || !self.hub_answers_phones(hub)
            || asked.holding.swap(true, SeqCst)
        {
            return;
        }
        let Ok(handle) = tokio::runtime::Handle::try_current() else {
            asked.holding.store(false, SeqCst);
            return;
        };
        let weak = self.me.clone();
        handle.spawn(async move {
            loop {
                let Some(core) = weak.upgrade() else { return };
                let Some(pause) = core.hub_questions_pass().await else {
                    // The next tick starts it again, if it is the main device
                    // again by then.
                    core.hub_questions_asked().holding.store(false, SeqCst);
                    return;
                };
                drop(core);
                if !pause.is_zero() {
                    tokio::time::sleep(pause).await;
                }
            }
        });
    }

    fn hub_answers_phones(&self, hub: &Shared) -> bool {
        hub.with(|r| r.node().collects_mail())
            && self.hub_own().is_some_and(|own| {
                let list = own.directory();
                let phone = |d: &madar_link::ListedDevice| d.standing == Standing::Carried;
                list.devices().iter().any(phone)
            })
    }

    /// One request to the server: this device's answers go with it, the next
    /// questions come back, and each is decided and written down here. How long
    /// to wait before the next; `None`: this device answers nobody (any more).
    pub(crate) async fn hub_questions_pass(&self) -> Option<Duration> {
        let hub = self.hub_running()?;
        if !self.hub_answers_phones(&hub) {
            *lock(&self.hub_questions_asked().answering) = Answering::default();
            return None;
        }
        let was = hub.with(|r| r.node().generation().cloned());
        let now = self.corrected_now_ms();
        let Some(request) = lock(&self.hub_questions_asked().answering).next(now) else {
            return Some(PAUSE);
        };
        let began = tokio::time::Instant::now();
        let said = self
            .hub_says("/devices/me/hub-questions", &request)
            .await
            .and_then(|text| read::<QuestionsAnswer>(&text));
        // The hub was switched off, or handed over, while the server held it:
        // what was asked is not this device's to answer.
        let hub = self.hub_running()?;
        if hub.with(|r| r.node().generation().cloned()) != was {
            lock(&self.hub_questions_asked().answering).refused();
            return Some(PAUSE);
        }
        match said {
            Ok(answer) => {
                let mut answering = lock(&self.hub_questions_asked().answering);
                hub.with(|r| r.questions_came(&mut answering, &answer));
                drop(answering);
                self.hub_hear();
                let nothing = answer.questions.is_empty()
                    && answer.taken.is_empty()
                    && answer.late.is_empty();
                Some(if nothing && began.elapsed() < PAUSE {
                    PAUSE
                } else {
                    Duration::ZERO
                })
            }
            Err(why) => {
                let now = self.corrected_now_ms();
                let then = {
                    let mut answering = lock(&self.hub_questions_asked().answering);
                    if matches!(&why, Failed::Status { code: Some(c), .. }
                        if c == "NOT_THE_HUB" || c == "BRANCH_HUB_OFF")
                    {
                        answering.refused();
                    }
                    answering.failed(now, &why)
                };
                match then {
                    Then::Wait => {}
                    Then::NewSession => self.hub_new_session(),
                    Then::NewList => {
                        self.hub_refresh_list().await;
                    }
                }
                Some(PAUSE)
            }
        }
    }

    /// Say something to the server as this device, whoever is signed in.
    pub(crate) async fn hub_says_as_device<B: serde::Serialize>(
        &self,
        path: &str,
        body: &B,
    ) -> Result<String, Failed> {
        let credential = self.device_credential().ok_or(Failed::NoCredential)?;
        let device = self.lan_device_id();
        let me = [
            (net::header::DEVICE, device.as_str()),
            (net::header::DEVICE_TOKEN, credential.as_str()),
        ];
        self.hub_said_by_server(path, body, None, &me).await
    }
}
