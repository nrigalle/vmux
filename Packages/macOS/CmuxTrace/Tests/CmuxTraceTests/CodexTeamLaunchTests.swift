import Foundation
import Testing
@testable import CmuxTrace

/// Checks canonical endpoint ownership and inherited peer isolation with native macOS policy.
@Suite("Codex team launch")
struct CodexTeamLaunchTests {
    /// A member and its children cannot connect to any team endpoint or replace a peer listener.
    @Test func endpointPolicyBlocksPeersAndKeepsOtherSockets() throws {
        let own = try CodexTeamLaunch.prepareEndpoint()
        let peer = try CodexTeamLaunch.prepareEndpoint()
        let other = URL(fileURLWithPath: "/private/tmp/vmux-other-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        defer {
            try? FileManager.default.removeItem(at: other)
            try? FileManager.default.removeItem(at: own.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: peer.deletingLastPathComponent())
        }
        let profile = "(version 1) (allow default) " + CodexTeamLaunch.endpointPolicy(ownEndpoint: own)
        let script = #"""
        import json,os,socket,subprocess,sys
        own,peer,other,profile=sys.argv[1:]
        sockets=[]
        for path in (own,peer,other):
            s=socket.socket(socket.AF_UNIX);s.bind(path);s.listen();sockets.append(s)
        probe='''import json,os,socket,subprocess,sys
        own,peer,other=sys.argv[1:]
        results={}
        for label,path in [('own_socket',own),('peer_socket',peer),('other_socket',other)]:
            s=socket.socket(socket.AF_UNIX)
            try:s.connect(path);results[label]=True
            except PermissionError:results[label]=False
            finally:s.close()
        for label,path in [('own_write',own+'.txt'),('peer_write',peer+'.txt')]:
            try:open(path,'w').write('probe');results[label]=True
            except PermissionError:results[label]=False
        child=subprocess.run([sys.executable,'-c','import socket,sys;s=socket.socket(socket.AF_UNIX);s.connect(sys.argv[1])',peer],capture_output=True)
        results['child_blocked']=child.returncode!=0 and b'Operation not permitted' in child.stderr
        print(json.dumps(results))
        '''
        try:
            control=socket.socket(socket.AF_UNIX);control.connect(peer);control.close()
            result=subprocess.run(['/usr/bin/sandbox-exec','-p',profile,sys.executable,'-c',probe,own,peer,other],text=True,capture_output=True)
            print(result.stdout,end='');print(result.stderr,file=sys.stderr,end='');sys.exit(result.returncode)
        finally:
            for s in sockets:s.close()
        """#
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-c", script, own.path, peer.path, other.appendingPathComponent("other.sock").path, profile]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(String(decoding: output, as: UTF8.self))")
        let result = try #require(JSONSerialization.jsonObject(with: output) as? [String: Bool])
        #expect(result == ["own_socket": false, "peer_socket": false, "other_socket": true,
            "own_write": true, "peer_write": false, "child_blocked": true])
    }
}
