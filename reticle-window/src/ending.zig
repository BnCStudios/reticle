//! Why the agent window ends, told by two threads that can end in any order. Not thread-safe. Host-neutral.

pub const Ending = struct {
    /// What went wrong in the window.
    host: ?anyerror = null,
    is_window_gone: bool = false,
    /// What went wrong for the actor. Null when the agent was simply done.
    actor: ?anyerror = null,

    pub fn failHost(self: *Ending, err: anyerror) void {
        if (self.host == null) self.host = err;
    }

    /// What ends the actor, or null while it goes on.
    pub fn fault(self: *const Ending) ?anyerror {
        return self.host orelse if (self.is_window_gone) error.WindowClosed else null;
    }

    /// What the program ends with, once both threads are done. An agent that was done before it could hear of
    /// the window does not make up for a window that failed.
    pub fn failure(self: *const Ending) ?anyerror {
        return self.actor orelse self.host;
    }
};
