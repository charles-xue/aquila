import { isAppLanguage } from '../lib/i18n'
import { useAppLanguage } from '../lib/AppLanguageProvider'

export default function LanguageControl() {
  const { language, setLanguage, translate } = useAppLanguage()

  return (
    <select
      className="app-language-control"
      value={language}
      onChange={(event) => {
        const nextLanguage = event.target.value
        if (isAppLanguage(nextLanguage)) setLanguage(nextLanguage)
      }}
      aria-label={translate('界面语言')}
    >
      <option value="zh-CN">简体中文</option>
      <option value="en">English</option>
      <option value="de">Deutsch</option>
    </select>
  )
}
