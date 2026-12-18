import SwiftUI

/// "A Git repository", wherever it lives (GitReposMark): GitHub's mark in the text colour, and
/// GitLab's in its own orange over the first's corner, with a cut between the two.
struct DSGitReposMark: View {
    var size: CGFloat = 24

    var body: some View {
        SwiftUI.Canvas { ctx, canvas in
            let s = canvas.width / 24
            let github = DSSVGPath.parse(DSSourceMarkPath.github)
                .applying(CGAffineTransform(scaleX: 0.625 * s, y: 0.625 * s))
            let gitlab = DSSVGPath.parse(DSSourceMarkPath.gitlab)
                .applying(CGAffineTransform(scaleX: s, y: s).translatedBy(x: 9, y: 9).scaledBy(x: 0.625, y: 0.625))
            ctx.drawLayer { layer in
                layer.fill(github, with: .foreground)
                // The cut: GitLab's shape and a stroke of 4 of its own units round it, cleared.
                layer.blendMode = .destinationOut
                layer.fill(gitlab, with: .color(.black))
                layer.stroke(gitlab, with: .color(.black), style: StrokeStyle(lineWidth: 4 * 0.625 * s, lineJoin: .round))
            }
            ctx.fill(gitlab, with: .color(Color(red: 0xfc / 255, green: 0x6d / 255, blue: 0x26 / 255)))
        }
        .foregroundStyle(DS.fg)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Docker's whale, one colour, in Docker's blue (DockerMark).
struct DSDockerMark: View {
    var size: CGFloat = 24

    var body: some View {
        SwiftUI.Canvas { ctx, canvas in
            let s = canvas.width / 24
            ctx.fill(DSSVGPath.parse(DSSourceMarkPath.docker).applying(CGAffineTransform(scaleX: s, y: s)),
                     with: .color(Color(red: 0x1d / 255, green: 0x63 / 255, blue: 0xed / 255)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// GitHub's mark, in the text colour (GitHubMark).
struct DSGitHubMark: View {
    var size: CGFloat = 16

    var body: some View {
        SwiftUI.Canvas { ctx, canvas in
            let s = canvas.width / 24
            ctx.fill(DSSVGPath.parse(DSSourceMarkPath.github).applying(CGAffineTransform(scaleX: s, y: s)), with: .foreground)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
