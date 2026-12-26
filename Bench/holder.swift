import Darwin

// Model a Codex process keeping rollouts open until the test closes stdin.
for path in CommandLine.arguments.dropFirst() {
    guard open(path,O_RDONLY)>=0 else { exit(1) }
}
var byte:UInt8=0
while read(STDIN_FILENO,&byte,1)<0 && errno==EINTR {}
