import jenkins.model.Jenkins

import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.PosixFilePermissions

def jenkins = Jenkins.get()
def agent = jenkins.getComputer('docker-linux')
def destination = Path.of('/run/jenkins-agent-auth/docker-linux.secret')
def permissions = PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString('rw-------'))
def temporary = Files.createTempFile(destination.parent, 'docker-linux-', '.secret', permissions)

try {
    Files.writeString(temporary, agent.jnlpMac)
    Files.move(temporary, destination, StandardCopyOption.REPLACE_EXISTING,
        StandardCopyOption.ATOMIC_MOVE)
} finally {
    Files.deleteIfExists(temporary)
}
