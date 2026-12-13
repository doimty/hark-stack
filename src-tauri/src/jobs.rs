//! Per-account operation leases. Dropping a future, including on early error,
//! always releases its slot. A late Stop cannot cancel the following request.
use std::{collections::HashMap, sync::Mutex};
use tokio::sync::oneshot;

#[derive(Default)]
pub struct Jobs(Mutex<HashMap<String, Job>>);
struct Job {
    request: String,
    cancel: Option<oneshot::Sender<()>>,
}
pub struct Lease<'a> { jobs: &'a Jobs, id: String }
impl Drop for Lease<'_> {
    fn drop(&mut self) {
        if let Ok(mut slots) = self.jobs.0.lock() { slots.remove(&self.id); }
    }
}
impl Jobs {
    pub fn begin(&self, id: &str, request: &str) -> Result<(Lease<'_>,oneshot::Receiver<()>),String> {
        let mut slots = self.0.lock().map_err(|_| "请重启应用")?;
        if slots.contains_key(id) { return Err("此账号有未完成的操作".into()); }
        let (tx,rx) = oneshot::channel();
        slots.insert(id.into(), Job {request:request.into(), cancel:Some(tx)});
        Ok((Lease {jobs:self, id:id.into()},rx))
    }
    pub fn exclusive(&self, id: &str) -> Result<Lease<'_>,String> {
        self.begin(id, "").map(|(lease,_)|lease)
    }
    pub fn cancel(&self, id: &str, request: &str) -> Result<(),String> {
        let mut slots = self.0.lock().map_err(|_| "请重启应用")?;
        if let Some(job) = slots.get_mut(id) {
            if !request.is_empty() && job.request==request {
                if let Some(tx)=job.cancel.take() { let _=tx.send(()); }
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn account_and_request_scoped_cancellation() {
        let jobs=Jobs::default();
        let (first,mut a)=jobs.begin("a","1").unwrap();
        let (_second,mut b)=jobs.begin("b","1").unwrap();
        assert!(jobs.exclusive("a").is_err());
        jobs.cancel("a","1").unwrap();
        assert!(a.try_recv().is_ok());
        assert!(b.try_recv().is_err());
        assert!(jobs.exclusive("a").is_err());
        drop(first);
        let (_new,mut next)=jobs.begin("a","2").unwrap();
        jobs.cancel("a","1").unwrap();
        assert!(next.try_recv().is_err());
        jobs.cancel("a","2").unwrap();
        assert!(next.try_recv().is_ok());
    }
}
