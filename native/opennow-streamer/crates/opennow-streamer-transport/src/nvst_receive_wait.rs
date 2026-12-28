//! Receives datagrams for the stream workers, with a time limit.
//!
//! On Windows a receive must not use the socket's own timeout. Windows keeps the
//! state of such a receive on the calling thread's stack, and a datagram that
//! arrives just as the timeout ends can still be written there after the call
//! returned. That overwrote a return address and crashed long sessions. Here the
//! state is on the heap and one receive stays pending until a datagram ends it,
//! so a time limit never cancels anything.
//!
//! It also lets a queued command end the wait. Windows rounds a 1 ms socket
//! timeout up to 12 ms or more, which sent input late and in bursts. The socket
//! itself stays blocking, because its sends rely on that. Other systems use the
//! socket's timeout, which they honour.

use std::io;
use std::net::{SocketAddr, UdpSocket};
use std::time::Duration;

#[cfg(windows)]
pub(crate) use windows_receive::{CommandSignal, DatagramReceiver};

#[cfg(not(windows))]
pub(crate) struct CommandSignal;

#[cfg(not(windows))]
impl CommandSignal {
    pub(crate) fn new() -> Self {
        Self
    }

    pub(crate) fn notify(&self) {}
}

#[cfg(not(windows))]
pub(crate) struct DatagramReceiver;

#[cfg(not(windows))]
impl DatagramReceiver {
    pub(crate) fn new(_: &UdpSocket) -> Self {
        Self
    }

    /// Relies on the read timeout already set on the socket.
    pub(crate) fn receive(
        &mut self,
        socket: &UdpSocket,
        buffer: &mut [u8],
        _: Duration,
        _: &CommandSignal,
    ) -> io::Result<(usize, SocketAddr)> {
        socket.recv_from(buffer)
    }
}

#[cfg(windows)]
mod windows_receive {
    use super::*;
    use std::net::{SocketAddrV4, SocketAddrV6};
    use std::os::windows::io::{AsRawSocket, RawSocket};
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::Foundation::{CloseHandle, HANDLE, WAIT_OBJECT_0, WAIT_TIMEOUT};
    use windows_sys::Win32::Networking::WinSock::{
        AF_INET, AF_INET6, SOCKADDR_INET, SOCKET, WSA_IO_INCOMPLETE, WSA_IO_PENDING, WSABUF,
        WSAEMSGSIZE, WSAGetLastError, WSAGetOverlappedResult, WSARecvFrom,
    };
    use windows_sys::Win32::System::IO::{CancelIoEx, OVERLAPPED};
    use windows_sys::Win32::System::Threading::{CreateEventW, SetEvent, WaitForMultipleObjects};

    /// Larger than any UDP payload, so a datagram is never cut off.
    const DATAGRAM_BYTES: usize = 65_536;

    struct Event(HANDLE);

    // SAFETY: an event handle may be used from any thread.
    unsafe impl Send for Event {}
    unsafe impl Sync for Event {}

    impl Event {
        /// A failed creation leaves a null handle, which makes the wait fail.
        fn new(manual_reset: bool) -> Self {
            Self(unsafe { CreateEventW(null(), i32::from(manual_reset), 0, null()) })
        }
    }

    impl Drop for Event {
        fn drop(&mut self) {
            if !self.0.is_null() {
                unsafe { CloseHandle(self.0) };
            }
        }
    }

    pub(crate) struct CommandSignal(Event);

    impl CommandSignal {
        pub(crate) fn new() -> Self {
            Self(Event::new(false))
        }

        pub(crate) fn notify(&self) {
            unsafe { SetEvent(self.0.0) };
        }
    }

    fn socket_address(address: &SOCKADDR_INET) -> Option<SocketAddr> {
        // SAFETY: every member starts with the family, which says which one is set.
        unsafe {
            match address.si_family {
                AF_INET => {
                    let address = address.Ipv4;
                    Some(SocketAddr::V4(SocketAddrV4::new(
                        address.sin_addr.S_un.S_addr.to_ne_bytes().into(),
                        u16::from_be(address.sin_port),
                    )))
                }
                AF_INET6 => {
                    let address = address.Ipv6;
                    Some(SocketAddr::V6(SocketAddrV6::new(
                        address.sin6_addr.u.Byte.into(),
                        u16::from_be(address.sin6_port),
                        address.sin6_flowinfo,
                        address.Anonymous.sin6_scope_id,
                    )))
                }
                _ => None,
            }
        }
    }

    /// Everything Windows writes to when a receive completes.
    struct Operation {
        overlapped: OVERLAPPED,
        source: SOCKADDR_INET,
        source_length: i32,
        flags: u32,
        datagram: [u8; DATAGRAM_BYTES],
    }

    /// Keeps at most one receive pending. A receive that outlasts its time limit
    /// stays pending and serves the next call.
    pub(crate) struct DatagramReceiver {
        socket: RawSocket,
        /// Owned heap memory, reached only through this pointer because Windows
        /// writes to it while a receive is pending.
        operation: *mut Operation,
        ready: Event,
        pending: bool,
    }

    impl DatagramReceiver {
        /// Must be dropped before `socket` is closed.
        pub(crate) fn new(socket: &UdpSocket) -> Self {
            Self {
                socket: socket.as_raw_socket(),
                operation: Box::into_raw(Box::new(Operation {
                    overlapped: OVERLAPPED::default(),
                    source: SOCKADDR_INET::default(),
                    source_length: 0,
                    flags: 0,
                    datagram: [0; DATAGRAM_BYTES],
                })),
                ready: Event::new(true),
                pending: false,
            }
        }

        fn start(&mut self) -> io::Result<()> {
            let operation = self.operation;
            // SAFETY: no receive is pending, so only this thread uses the operation.
            // It outlives the receive: `drop` waits for a pending one.
            let result = unsafe {
                (*operation).overlapped = OVERLAPPED {
                    hEvent: self.ready.0,
                    ..OVERLAPPED::default()
                };
                (*operation).source_length = size_of::<SOCKADDR_INET>() as i32;
                (*operation).flags = 0;
                let buffer = WSABUF {
                    len: DATAGRAM_BYTES as u32,
                    buf: (&raw mut (*operation).datagram).cast(),
                };
                WSARecvFrom(
                    self.socket as SOCKET,
                    &buffer,
                    1,
                    null_mut(),
                    &raw mut (*operation).flags,
                    (&raw mut (*operation).source).cast(),
                    &raw mut (*operation).source_length,
                    &raw mut (*operation).overlapped,
                    None,
                )
            };
            if result != 0 {
                let error = unsafe { WSAGetLastError() };
                if error != WSA_IO_PENDING {
                    return Err(io::Error::from_raw_os_error(error));
                }
            }
            self.pending = true;
            Ok(())
        }

        /// Returns `None` while the receive is still pending.
        fn finish(&mut self, wait: bool) -> Option<io::Result<usize>> {
            let (mut length, mut flags) = (0, 0);
            let completed = unsafe {
                WSAGetOverlappedResult(
                    self.socket as SOCKET,
                    &raw const (*self.operation).overlapped,
                    &mut length,
                    i32::from(wait),
                    &mut flags,
                )
            };
            if completed == 0 {
                let error = unsafe { WSAGetLastError() };
                if error == WSA_IO_INCOMPLETE {
                    return None;
                }
                self.pending = false;
                return Some(Err(io::Error::from_raw_os_error(error)));
            }
            self.pending = false;
            Some(Ok(length as usize))
        }

        /// Returns `TimedOut` when a command arrives or `wait` ends first.
        pub(crate) fn receive(
            &mut self,
            _: &UdpSocket,
            buffer: &mut [u8],
            wait: Duration,
            commands: &CommandSignal,
        ) -> io::Result<(usize, SocketAddr)> {
            if !self.pending {
                self.start()?;
            }
            let result = match self.finish(false) {
                Some(result) => result,
                None => {
                    let events = [self.ready.0, commands.0.0];
                    let milliseconds =
                        u32::try_from(wait.as_micros().div_ceil(1_000)).unwrap_or(u32::MAX - 1);
                    const COMMAND: u32 = WAIT_OBJECT_0 + 1;
                    match unsafe { WaitForMultipleObjects(2, events.as_ptr(), 0, milliseconds) } {
                        WAIT_OBJECT_0 => {}
                        COMMAND | WAIT_TIMEOUT => return Err(io::ErrorKind::TimedOut.into()),
                        _ => return Err(io::Error::last_os_error()),
                    }
                    self.finish(false).ok_or(io::ErrorKind::TimedOut)?
                }
            };
            // SAFETY: the receive has completed, so Windows no longer uses the operation.
            let operation = unsafe { &*self.operation };
            let datagram = &operation.datagram[..result?];
            let source = socket_address(&operation.source).ok_or(io::ErrorKind::InvalidData)?;
            // The same error as `recv_from` for a buffer that is too small.
            buffer
                .get_mut(..datagram.len())
                .ok_or_else(|| io::Error::from_raw_os_error(WSAEMSGSIZE))?
                .copy_from_slice(datagram);
            Ok((datagram.len(), source))
        }
    }

    impl Drop for DatagramReceiver {
        fn drop(&mut self) {
            if self.pending {
                unsafe {
                    CancelIoEx(
                        self.socket as HANDLE,
                        &raw const (*self.operation).overlapped,
                    )
                };
                self.finish(true);
            }
            // Freeing memory that Windows may still write to is the crash described above.
            if !self.pending {
                drop(unsafe { Box::from_raw(self.operation) });
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const WAIT: Duration = Duration::from_millis(10);

    fn sockets(address: &str) -> (UdpSocket, UdpSocket) {
        let socket = UdpSocket::bind(address).unwrap();
        socket.set_read_timeout(Some(WAIT)).unwrap();
        let peer = UdpSocket::bind(address).unwrap();
        peer.connect(socket.local_addr().unwrap()).unwrap();
        (socket, peer)
    }

    fn receive(
        receiver: &mut DatagramReceiver,
        socket: &UdpSocket,
        buffer: &mut [u8],
    ) -> io::Result<(usize, SocketAddr)> {
        receiver.receive(socket, buffer, WAIT, &CommandSignal::new())
    }

    #[test]
    fn a_datagram_sent_after_a_timeout_arrives_once_with_its_source() {
        for address in ["127.0.0.1:0", "[::1]:0"] {
            let (socket, peer) = sockets(address);
            let mut receiver = DatagramReceiver::new(&socket);
            let mut buffer = [0; 2_048];
            for size in [1_304, 0, 1] {
                let error = receive(&mut receiver, &socket, &mut buffer).unwrap_err();
                assert!(matches!(
                    error.kind(),
                    io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock
                ));
                let sent: Vec<u8> = (0..size).map(|index| index as u8).collect();
                peer.send(&sent).unwrap();
                let (length, source) = receive(&mut receiver, &socket, &mut buffer).unwrap();
                assert_eq!(buffer[..length], sent);
                assert_eq!(source, peer.local_addr().unwrap());
            }
        }
    }

    #[cfg(windows)]
    #[test]
    fn a_datagram_larger_than_the_buffer_is_an_error() {
        let (socket, peer) = sockets("127.0.0.1:0");
        let mut receiver = DatagramReceiver::new(&socket);
        peer.send(&[1; 65]).unwrap();
        peer.send(&[2; 64]).unwrap();
        let mut buffer = [0; 64];
        assert!(receive(&mut receiver, &socket, &mut buffer).is_err());
        assert_eq!(receive(&mut receiver, &socket, &mut buffer).unwrap().0, 64);
        assert_eq!(buffer, [2; 64]);
    }

    #[test]
    fn queued_datagrams_arrive_in_order_and_the_socket_outlives_the_receiver() {
        let (socket, peer) = sockets("127.0.0.1:0");
        let mut buffer = [0; 64];
        for round in 0..3_u8 {
            let mut receiver = DatagramReceiver::new(&socket);
            for index in 0..50 {
                peer.send(&[round, index]).unwrap();
            }
            for index in 0..50 {
                let (length, _) = receive(&mut receiver, &socket, &mut buffer).unwrap();
                assert_eq!(buffer[..length], [round, index]);
            }
            // Dropped with a receive pending, which must not take the next datagram.
            receive(&mut receiver, &socket, &mut buffer).unwrap_err();
        }
        peer.send(b"last").unwrap();
        assert_eq!(socket.recv(&mut buffer).unwrap(), 4);
    }
}
