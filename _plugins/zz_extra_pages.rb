require 'json'

# 확장 페이지: 읍면동×지목 / 시군구×용도지역(토지) / 시군구×건물용도(상가·공장)
# 자료는 scripts/process_land.py 가 만드는 _rawdata/ex_{시도}.json. LandGenerator(:normal) 뒤, 사이트맵(:lowest) 앞에서 돈다.
module Jekyll
  class LandExtraGenerator < Generator
    safe true
    priority :low

    # 상가 자료의 건물용도는 줄임말로 와서 화면에 쓸 때만 풀어 쓴다
    USE_LABEL = {
      '교육연구' => '교육연구시설', '숙박' => '숙박시설', '업무' => '업무시설', '판매' => '판매시설',
      '제1종근린생활' => '제1종 근린생활시설', '제2종근린생활' => '제2종 근린생활시설'
    }.freeze

    def self.slug(s)
      s.to_s.strip.gsub(%r{[\/\\?#%&\s·]+}, '-')
    end

    def self.href(*parts)
      '/' + parts.map { |p| p.to_s.gsub(' ', '%20') }.join('/') + '/'
    end

    def self.label(r)
      case r['x']
      when 'dj' then LandGenerator::JM_LABEL[r['key']] || r['key']
      when 'zone' then r['key']
      else USE_LABEL[r['key']] || r['key']
      end
    end

    def self.url(r)
      case r['x']
      when 'dj' then href('land-type', r['do'], r['sg'], r['key'], r['dong'])
      when 'zone' then href('land-zone', r['do'], r['sg'], slug(r['key']))
      else href('use', r['k'], r['do'], r['sg'], slug(r['key']))
      end
    end

    def generate(site)
      dir = File.join(site.source, '_rawdata')
      recs = Dir.glob(File.join(dir, 'ex_*.json')).sort.flat_map { |f| JSON.parse(File.read(f, encoding: 'utf-8')) }
      return if recs.empty?

      meta = JSON.parse(File.read(File.join(dir, 'land_meta.json'), encoding: 'utf-8'))
      latest = LText.date(meta['latest'])
      periods = LandGenerator.periods(meta['built'])

      dj = recs.select { |r| r['x'] == 'dj' }
      dj_by_dong = dj.group_by { |r| [r['do'], r['sg'], r['dong']] }
      dj_by_sgjm = dj.group_by { |r| [r['do'], r['sg'], r['key']] }
      grouped = recs.reject { |r| r['x'] == 'dj' }
      by_sg = grouped.group_by { |r| [r['x'], r['k'], r['do'], r['sg']] }
      by_key = grouped.group_by { |r| [r['x'], r['k'], r['key']] }
      by_do_key = grouped.group_by { |r| [r['x'], r['k'], r['do'], r['key']] }

      recs.each do |r|
        if r['x'] == 'dj'
          peers = (dj_by_sgjm[[r['do'], r['sg'], r['key']]] || []).reject { |o| o.equal?(r) }.sort_by { |o| -o['n'] }.first(12)
          siblings = (dj_by_dong[[r['do'], r['sg'], r['dong']]] || []).reject { |o| o.equal?(r) }.sort_by { |o| -o['n'] }
        else
          peers = (by_do_key[[r['x'], r['k'], r['do'], r['key']]] || []).reject { |o| o.equal?(r) }.sort_by { |o| -o['med'] }.first(15)
          siblings = (by_sg[[r['x'], r['k'], r['do'], r['sg']]] || []).reject { |o| o.equal?(r) }.sort_by { |o| -o['n'] }
        end
        site.pages << ExtraPage.new(site, r, peers, siblings, latest, periods)
      end

      by_key.each { |(x, k, key), list| site.pages << ExtraKeyPage.new(site, x, k, key, list, latest) }
      grouped.map { |r| [r['x'], r['k']] }.uniq.each do |x, k|
        keys = by_key.select { |(xx, kk, _), _| xx == x && kk == k }.map { |(_, _, key), l| [key, l] }.sort_by { |_, l| -l.sum { |r| r['n'] } }
        site.pages << ExtraTopPage.new(site, x, k, keys, latest)
      end

      attach_links(site, dj_by_dong, dj_by_sgjm, by_sg)
      Jekyll.logger.info 'LandExtra:', "읍면동×지목 #{dj.size} / 용도지역 #{grouped.count { |r| r['x'] == 'zone' }} / 건물용도 #{grouped.count { |r| r['x'] == 'use' }}"
    end

    private

    # 기존 허브·지목 페이지에 새 페이지로 가는 링크를 붙인다
    def attach_links(site, dj_by_dong, dj_by_sgjm, by_sg)
      chip = lambda do |r, name|
        { 'name' => name, 'url' => LandExtraGenerator.url(r), 'sub' => LText.py(r['med']) }
      end
      site.pages.each do |p|
        blocks = []
        case p.data['layout']
        when 'hub'
          k = p.data['k']
          d = p.data['doShort']
          sg = p.data['sigungu']
          if p.data['level'] == 'dong' && k == 'land'
            l = (dj_by_dong[[d, sg, p.data['dong']]] || []).sort_by { |r| -r['n'] }
            blocks << { 'title' => "🌾 #{p.data['dong']} 지목별 시세", 'links' => l.map { |r| chip.call(r, LandExtraGenerator.label(r)) } } unless l.empty?
          elsif p.data['level'] == 'sg' && k == 'land'
            l = (by_sg[['zone', 'land', d, sg]] || []).sort_by { |r| -r['n'] }
            blocks << { 'title' => '🗺️ 용도지역별 땅값', 'links' => l.map { |r| chip.call(r, r['key']) } } unless l.empty?
          elsif p.data['level'] == 'sg' && (k == 'shop' || k == 'factory')
            l = (by_sg[['use', k, d, sg]] || []).sort_by { |r| -r['n'] }
            blocks << { 'title' => '🏷️ 건물용도별 시세', 'links' => l.map { |r| chip.call(r, LandExtraGenerator.label(r)) } } unless l.empty?
          end
        when 'kindindex'
          k = p.data['k']
          if k == 'land' && by_sg.keys.any? { |x, kk, _, _| x == 'zone' && kk == 'land' }
            blocks << { 'title' => '🗺️ 용도지역으로 찾기', 'links' => [{ 'name' => '용도지역별 땅값', 'url' => '/land-zone/', 'sub' => '전국 비교' }] }
          elsif by_sg.keys.any? { |x, kk, _, _| x == 'use' && kk == k }
            blocks << { 'title' => '🏷️ 건물용도로 찾기', 'links' => [{ 'name' => '건물용도별 시세', 'url' => "/use/#{k}/", 'sub' => '전국 비교' }] }
          end
        when 'jimok'
          l = (dj_by_sgjm[[p.data['doShort'], p.data['sigungu'], p.data['jm']]] || []).sort_by { |r| -r['n'] }
          blocks << { 'title' => "📍 동·리별 #{p.data['label']} 시세", 'links' => l.first(60).map { |r| chip.call(r, r['dong']) } } unless l.empty?
        end
        p.data['exLinks'] = blocks unless blocks.empty?
      end
    end
  end

  class ExtraPage < LBasePage
    def initialize(site, r, peers, siblings, latest, periods)
      x = r['x']
      k = r['k']
      info = LandGenerator::KINDS[k]
      key = r['key']
      label = LandExtraGenerator.label(r)
      area = "#{r['do']} #{r['sg']}"
      place = x == 'dj' ? "#{area} #{r['dong']}" : area
      setup(site, LandExtraGenerator.url(r).gsub('%20', ' ')[1..-2], 'extra')

      data['x'] = x
      data['info'] = info
      data['place'] = place
      data['label'] = label
      data['latest'] = latest
      data['n'] = f(r['n'])
      data['n12'] = f(r['n12'])
      data['med'] = LText.py(r['med'])
      data['medSqm'] = LText.fmt((r['med'] / 3.3058).round)
      data['mp'] = LText.man(r['mp'])
      data['wRows'] = LandGenerator.win_rows(r, periods)
      data['tRecent'] = LandGenerator.trade_rows(r, k)
      data['zones'] = x == 'zone' ? [] : r['z'].map { |z, n| { 'z' => z, 'n' => f(n) } }
      data['tRows'] = x == 'zone' ? LandGenerator.type_rows(r, k) : []
      data['isLand'] = k == 'land'

      crumbs = [{ 'name' => info['name'], 'url' => "/#{k}/" },
                { 'name' => r['do'], 'url' => LandExtraGenerator.href(k, r['do']) },
                { 'name' => r['sg'], 'url' => LandExtraGenerator.href(k, r['do'], r['sg']) }]
      crumbs << { 'name' => r['dong'], 'url' => LandExtraGenerator.href(k, r['do'], r['sg'], r['dong']) } if x == 'dj'
      data['crumbs'] = crumbs

      c = r['w'][0][0] >= 3 && r['w'][1][0] >= 3 ? LText.chg(r['w'][0][1], r['w'][1][1]) : nil
      cur_med = r['w'][0][0] >= 3 ? '최근 12개월' : '최근 36개월'
      data['medLabel'] = "#{cur_med} 평당 가격 (중앙값)"

      subject =
        case x
        when 'dj' then "#{place} #{label}"
        when 'zone' then "#{place} #{label} 토지"
        else "#{place} #{label}"
        end
      h1 =
        case x
        when 'dj' then "#{info['icon']} #{place} #{label} 시세"
        when 'zone' then "🗺️ #{place} #{label} 땅값"
        else "#{info['icon']} #{place} #{label} 매매 시세"
        end
      data['h1'] = "#{h1} (#{latest[0, 4]})"
      data['sub'] = "#{info['long']} · 최근 36개월 #{data['n']}건 · 최근 12개월 #{data['n12']}건"

      s = +"#{subject}의 매매는 최근 36개월 #{data['n']}건(최근 12개월 #{data['n12']}건)이 신고됐습니다. #{cur_med} 평당 가격 중앙값은 #{data['med']}(㎡당 약 #{data['medSqm']}만원), 거래금액 중앙값은 #{data['mp']}입니다. "
      s << "직전 12개월과 비교하면 평당 중앙값이 #{LText.pct(c)} 변동했습니다. " if c
      if x == 'zone' && (t0 = r['t'].first)
        s << "가장 많이 거래된 지목은 #{LandGenerator::JM_LABEL[t0[0]] || t0[0]}(#{f(t0[1])}건, 평당 #{LText.py(t0[2])})입니다. "
      end
      s << "주요 용도지역은 #{r['z'].first(2).map { |z, _| z }.join('·')}입니다." if x != 'zone' && !r['z'].empty?
      data['summary'] = s

      data['peerTitle'] =
        case x
        when 'dj' then "📍 #{r['sg']} 다른 동·리의 #{label}"
        else "📍 #{r['do']} 다른 시군구의 #{label} (평당가 높은 순)"
        end
      data['peers'] = peers.map do |o|
        { 'name' => x == 'dj' ? o['dong'] : o['sg'], 'url' => LandExtraGenerator.url(o), 'n' => f(o['n']), 'med' => LText.py(o['med']) }
      end
      data['sibTitle'] = x == 'dj' ? "#{r['dong']} 다른 지목" : "#{r['sg']} 다른 #{x == 'zone' ? '용도지역' : '건물용도'}"
      data['siblings'] = siblings.map { |o| { 'name' => LandExtraGenerator.label(o), 'url' => LandExtraGenerator.url(o), 'med' => LText.py(o['med']) } }
      data['moreUrl'] = x == 'dj' ? LandExtraGenerator.href('land-type', r['do'], r['sg'], key) : LandExtraGenerator.href(x == 'zone' ? 'land-zone' : "use/#{k}", LandExtraGenerator.slug(key))
      # 지목 허브(land-type/시도/시군구/지목)는 거래가 있는 주요 지목이면 항상 있다
      data['moreName'] = x == 'dj' ? "#{r['sg']} #{label} 전체" : "전국 #{label} 비교"
      data['hubUrl'] = LandExtraGenerator.href(k, r['do'], r['sg'])
      data['hubName'] = "#{r['sg']} #{info['title']} 전체"

      title_tail = x == 'use' ? '실거래가·평당가' : '평당가·실거래가'
      seo("#{subject} #{x == 'zone' ? '땅값' : '시세'} - #{title_tail} #{latest[0, 4]}",
          "#{subject} 매매 실거래가: #{cur_med} 평당 #{data['med']}, 최근 12개월 거래 #{data['n12']}건. 기간별 평당가 변화와 최근 거래 내역.")
      pairs = [["#{subject} 평당 가격은 얼마인가요?", "#{cur_med} 신고된 거래의 평당 가격 중앙값은 #{data['med']}입니다. 평당가는 거래금액을 #{info['basis']}(평)으로 나눈 값이며, 위치·도로·모양에 따라 개별 물건은 크게 다릅니다."]]
      if x == 'zone'
        pairs << ['용도지역은 어디에서 확인하나요?', '토지이음(eum.go.kr)의 토지이용계획에서 필지별 용도지역·지구와 행위 제한을 확인할 수 있습니다. 같은 지역이라도 용도지역에 따라 지을 수 있는 건물과 가격이 달라집니다.']
      else
        pairs << ['지번이 일부만 보이는 이유는 무엇인가요?', '국토교통부 실거래가 공개 자료가 개인정보 보호를 위해 지번 일부를 가려서 제공하기 때문입니다. 정확한 위치는 공식 실거래가 공개시스템에서 확인하세요.']
      end
      faq(pairs)
    end
  end

  # 용도지역·건물용도 하나를 전국 시군구로 비교
  class ExtraKeyPage < LBasePage
    def initialize(site, x, k, key, list, latest)
      info = LandGenerator::KINDS[k]
      slug = LandExtraGenerator.slug(key)
      setup(site, x == 'zone' ? "land-zone/#{slug}" : "use/#{k}/#{slug}", 'extraindex')
      name = x == 'zone' ? key : (LandExtraGenerator::USE_LABEL[key] || key)
      what = x == 'zone' ? "#{name} 땅값" : "#{name} 매매 시세"
      n = list.sum { |r| r['n'] }
      data['info'] = info
      data['h1'] = "전국 #{what} 비교 (#{latest[0, 4]})"
      data['sub'] = "#{list.size}개 시군구 · 최근 36개월 #{f(n)}건"
      data['summary'] = "#{name} 거래가 있는 시군구를 평당 가격 중앙값이 높은 순서로 정리했습니다. 거래 건수가 적은 시군구는 제외했습니다."
      data['indexUrl'] = x == 'zone' ? '/land-zone/' : "/use/#{k}/"
      data['indexName'] = x == 'zone' ? '용도지역 전체' : "#{info['name']} 건물용도 전체"
      data['rows'] = list.sort_by { |r| -r['med'] }.each_with_index.map do |r, i|
        { 'rank' => i + 1, 'name' => "#{r['do']} #{r['sg']}", 'url' => LandExtraGenerator.url(r), 'n' => f(r['n']), 'med' => LText.py(r['med']), 'mp' => LText.man(r['mp']) }
      end
      seo("전국 #{what} 비교 - 시군구별 평당가 #{latest[0, 4]}", "#{what}을 #{list.size}개 시군구별 평당 가격 중앙값과 거래 건수로 비교합니다.")
    end
  end

  class ExtraTopPage < LBasePage
    def initialize(site, x, k, keys, latest)
      info = LandGenerator::KINDS[k]
      setup(site, x == 'zone' ? 'land-zone' : "use/#{k}", 'extraindex')
      what = x == 'zone' ? '용도지역별 땅값' : "건물용도별 #{info['name']} 시세"
      data['info'] = info
      data['h1'] = "#{what} (#{latest[0, 4]})"
      data['sub'] = "#{keys.size}개 #{x == 'zone' ? '용도지역' : '건물용도'}"
      data['summary'] = "#{x == 'zone' ? '토지 용도지역' : '건물용도'}을 고르면 전국 시군구별 평당 가격을 비교할 수 있습니다."
      data['indexUrl'] = "/#{k}/"
      data['indexName'] = "#{info['name']} 전체"
      data['chips'] = keys.map { |key, l| { 'name' => x == 'zone' ? key : (LandExtraGenerator::USE_LABEL[key] || key), 'url' => LandExtraGenerator.href(x == 'zone' ? 'land-zone' : "use/#{k}", LandExtraGenerator.slug(key)), 'sub' => "#{l.size}곳" } }
      seo("#{what} - 전국 시군구 비교 #{latest[0, 4]}", "#{what}을 전국 시군구 단위로 비교합니다. 평당 가격 중앙값과 거래 건수.")
    end
  end
end
