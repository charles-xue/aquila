package models

import "runtime"

const DiarizerID = "nemotron-diarization"

var nemoSpeech = []string{
	"https://github.com/NVIDIA/NeMo-Speech.cpp/releases/download/v0.3.0",
	"https://modelscope.cn/models/ACAne0320/NeMo-Speech.cpp/resolve/master/v0.3.0",
}

func runtimeArchive(gpu bool) (File, bool) {
	switch runtime.GOOS + "/" + runtime.GOARCH {
	case "darwin/arm64":
		return File{"nemo-speech-0.3.0-macos-aarch64-metal.tar.gz", 7239335, "2b972ed8b5dba07492212acf8cb75cbf34ecb141198ffa1997febe84b7c4d9ed"}, true
	case "windows/amd64":
		if gpu {
			return File{"nemo-speech-0.3.0-windows-x86_64-vulkan.zip", 22417032, "72b3b8b41bfe2be0320eff4e9d310594e4f99deefcde4a157799a039656963ce"}, true
		}
		return File{"nemo-speech-0.3.0-windows-x86_64-cpu.zip", 8694509, "4ed9740e361e4653f56c3dce7d1e81883a1c8b831c1bd7d01567fff1130b5b05"}, true
	case "linux/amd64":
		if gpu {
			return File{"nemo-speech-0.3.0-linux-x86_64-vulkan.tar.gz", 19482397, "2a8b2ca4610b6ea5d659ba10794526f6e5a77fb1623d52c35272a9fd1f74abac"}, true
		}
		return File{"nemo-speech-0.3.0-linux-x86_64-cpu.tar.gz", 9605101, "255f12b722ab15b2a38a51cf125d56e3fa97058b528f7e895b39d6a473deb06e"}, true
	case "linux/arm64":
		return File{"nemo-speech-0.3.0-linux-aarch64-cpu.tar.gz", 9064856, "56858eaf50d19b05902c043f65d0057352bdc107ae380c41053bfbddfc204bf1"}, true
	}
	return File{}, false
}

func Diarizer(gpu bool) Model {
	m := Model{
		ID: DiarizerID, Family: "Nemotron", Label: "3 Diarization", Dir: "nemotron-diarization",
		Repo: "nvidia/Nemotron-3-Diarization", Rev: "main",
		ModelScope: "nv-community/Nemotron-3-Diarization", MSRev: "master",
		Files: []File{
			{"Nemotron-3-Diarization.q8_0.gguf", 107012128, "08456d9e22cd9a323c0364d98375f3746d6e68507ebb705cd46438c534c7a3a1"},
		},
	}
	if a, ok := runtimeArchive(gpu); ok {
		m.Archive = &Archive{Name: a.Name, Size: a.Size, SHA256: a.SHA256, Links: links(a.Name)}
	}
	for _, f := range m.Files {
		m.Size += f.Size
	}
	if m.Archive != nil {
		m.Size += m.Archive.Size
	}
	return m
}

func Diarized() bool {
	_, ok := runtimeArchive(false)
	return ok
}

func links(name string) []string {
	out := make([]string, len(nemoSpeech))
	for i, base := range nemoSpeech {
		out[i] = base + "/" + name
	}
	return out
}
