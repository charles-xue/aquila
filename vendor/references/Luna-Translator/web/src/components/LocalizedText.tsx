import { useAppLanguage } from '../lib/AppLanguageProvider'

export default function LocalizedText({ source }: { source: string }) {
  const { translate } = useAppLanguage()
  return translate(source)
}
