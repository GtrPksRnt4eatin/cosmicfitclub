class ClassDefRoutes < Sinatra::Base

  ###################################### CONFIG ###################################################

  register Sinatra::Auth
  use JwtAuth

  configure do
    enable :cross_origin
  end

  before do
    content_type :json
    cache_control :no_store
    origin_ok = ['https://video.cosmicfitclub.com', 'https://localhost:3000'].include? request.env["HTTP_ORIGIN"]
    response.headers['Access-Control-Allow-Origin'] = request.env["HTTP_ORIGIN"] if origin_ok
    response.headers['Access-Control-Allow-Credentials'] = 'true'
  end

  ###################################### CONFIG #####################################################

  ####################################### LISTS #####################################################

  get '/' do
    ClassDef.list_active.map(&:adminpage_view).to_json
  end

  get '/ranked_list' do
    ClassdefSchedule.get_class_page_rankings.map { |x| ClassDef[x].adminpage_view }.to_json
  end

  get '/admin_grouped' do
    active_all = ClassDef.list_active
    active     = active_all.select { |c| c.schedules.count > 0 }
                           .sort_by { |c|
                             earliest = c.schedules.map { |s|
                               byday = s.rrule.to_s[/BYDAY=([A-Z]+)/i, 1] || 'SU'
                               [ClassdefSchedule::DOW_ORDER[byday] || 7, s.start_time.to_s]
                             }.min || [7, '']
                             earliest
                           }
                           .map(&:adminpage_view)
    inactive   = active_all.select { |c| c.schedules.count == 0 }.map { |c| c.adminpage_view.merge(:occurrence_count => c.occurrences.count) }
    cancelled  = ClassDef.where(:deactivated => true).order(:name).all.map { |c|
      occ_count = c.occurrences.count
      exc_count = c.exceptions.count
      { :id => c.id, :name => c.name, :image_url => c.thumbnail_image,
        :occurrence_count => occ_count,
        :safe_to_delete   => (occ_count == 0) }
    }
    { :active => active, :inactive => inactive, :cancelled => cancelled }.to_json
  end

  ####################################### LISTS #####################################################

  ################################## CLASSDEF CRUD ##################################################

  get '/:id' do
    id       = Integer(params[:id]) rescue pass
    classdef = ClassDef[ id ]           or halt(404, "ClassDef Doesn't Exist")
    occ_count = classdef.occurrences.count
    JSON.parse(classdef.to_json).merge(
      'occurrence_count' => occ_count,
      'safe_to_delete'   => classdef.deactivated && occ_count == 0
    ).to_json
  end

  post '/' do
    if ClassDef[params[:id]].nil?
      classdef = ClassDef.create(name: params[:name], description: params[:description], image: params[:image], position: ClassDef.max(:position) + 1)
    else
      classdef = ClassDef[params[:id]]
      classdef.update_fields(params, [ :name, :description, :location_id ] )
      classdef.update( :image => params[:image] ) unless params[:image].nil?
    end
    classdef.to_json
  end

  delete '/:id' do
    id       = Integer(params[:id]) rescue halt(401, "ID Must Be Numeric" )
    classdef = ClassDef[ id ]           or halt(404, "Class Definition not found.")
    classdef.deactivate                 or halt(403, "Class Couldn't be deactivated")
    {}.to_json
  end

  delete '/:id/force' do
    id       = Integer(params[:id]) rescue halt(401, "ID Must Be Numeric")
    classdef = ClassDef[ id ]           or halt(404, "Class Definition not found.")
    halt(403, "Class must be deactivated first")    unless classdef.deactivated
    halt(403, "Class has occurrence records")        if classdef.occurrences.count > 0
    classdef.exceptions.each(&:destroy)
    classdef.destroy
    {}.to_json
  end

  ################################## CLASSDEF CRUD ##################################################

  ################################# CLASSDEF PROPS ##################################################

  post '/:id/image' do
    cls = ClassDef[params[:id]] or halt(404,'classdef not found')
    cls.update( :image => params[:image] )
    status 204; {}.to_json
  end

  ################################# CLASSDEF PROPS ##################################################

  get '/:id/thumb' do
    classdef = ClassDef[params[:id]] or halt 404
    content_type classdef.thumb(:small).try(:mime_type)
    send_file classdef.thumb(:small).try(:download).try(:path)
  end

  # Generate a 4x6 printable poster with QR for public class page
  ## route '/:id/print_4x6_qr' removed; use schedule-level generator instead

  post '/:id/moveup' do
    id       = Integer(params[:id]) rescue halt(401, "ID Must Be Numeric" )
    classdef = ClassDef[ id ]           or halt(404, 'Class Definition not found.')
    classdef.move(true)
    status 200
    {}.to_json
  end

  post '/:id/movedn' do
    id       = Integer(params[:id]) rescue halt(401, "ID Must Be Numeric" )
    classdef = ClassDef[id]             or halt(404, 'Class Definition not found.')
    classdef.move(false)
    status 200
    {}.to_json
  end

  get '/:id/next_occurrences/:count' do
    id       = Integer(params[:id]) rescue halt(401, "ID Must Be Numeric")
    classdef = ClassDef[ id ]           or halt(404, 'Class Definition not found.')
    classdef.get_next_occurrences(params[:count]).to_json
  end

  ###################### SCHEDULES #######################################

  get '/:id/schedules' do
    id   = Integer(params[:id]) rescue halt(401, "ID Must Be Numeric" )
    cdef = ClassDef[params[:id]]    or halt(404, 'Class Definition not found.')
    cdef.schedules.map { |s|
      JSON.parse(s.to_json).merge(
        'image_url'    => s.img_url,
        'meeting_time' => s.simple_meeting_time_description_with_staff(false),
        'teacher_names' => s.teacher_names,
        'location_name' => s.location.try(:name)
      )
    }.to_json
  end

  post '/:id/schedules' do
    data = JSON.parse(request.body.read)
    id = data['id']
    silent = data.delete('silent')
    data.delete('id')
    if id == 0
      schedule = ClassDef[params[:id]].create_schedule(data)
    else
      schedule = ClassdefSchedule[id]           or halt(404, 'Schedule not found')
      schedule.update(data)
    end
    Slack.website_scheduling("#{Customer[session[:customer_id]].name} changed the class schedule: \r\n#{schedule.description_line}") unless silent
    schedule.to_json
  end 

  get '/schedules/:id' do
    id    = Integer(params[:id])      rescue halt(401, "ID Must Be Numeric" )
    sched = ClassdefSchedule[params[:id]] or halt(404, 'Class Schedule not found.')
    sched.details_hash.merge(
      :classdef_id  => sched.classdef_id,
      :rrule_raw    => sched.rrule,
      :start_time   => sched.start_time.to_s,
      :end_time     => sched.end_time.to_s,
      :location_id  => sched.location_id,
      :location_name => sched.location.try(:name),
      :instructors  => sched.teachers.map(&:id),
      :capacity     => sched.capacity
    ).to_json
  end

  # Generate a 4x6 flyer for a specific schedule (timeslot)
  get '/schedules/:id/generate_flyer' do
    id    = Integer(params[:id])      rescue halt(401, "ID Must Be Numeric" )
    sched = ClassdefSchedule[id] or halt(404, 'Schedule not found')
    begin
      img_url = sched.img_url rescue nil
      x = {
        :classdef_id => sched.classdef_id,
        :img => img_url,
        :lines => sched.poster_lines,
        :location_id => sched.location_id || sched.classdef.try(:location_id) || 2
      }
      img = SchedulePromo::generate4x6(x)
      img.format 'jpg'
      content_type 'image/jpeg'
      body img.to_blob
    rescue StandardError => e
      STDERR.puts "SchedulePromo::generate4x6(sched) error: #{e.class}: #{e.message}\n#{e.backtrace.join("\n")}" rescue nil
      content_type 'text/plain'
      status 500
      body "Failed to generate schedule flyer: #{e.class}: #{e.message}\n\nBacktrace:\n#{e.backtrace.join("\n")}"
    end
  end

  # Generate a 4x6 sheet with three 2x4 flyers (3-up) for a specific schedule
  get '/schedules/:id/generate_3up_2x4' do
    id    = Integer(params[:id])      rescue halt(401, "ID Must Be Numeric" )
    sched = ClassdefSchedule[id] or halt(404, 'Schedule not found')
    begin
      img_url = sched.img_url rescue nil
      x = {
        :classdef_id => sched.classdef_id,
        :img => img_url,
        :lines => sched.poster_lines,
        :location_id => sched.location_id || sched.classdef.try(:location_id) || 2
      }
      img = SchedulePromo::generate4x6_3up_2x4(x)
      img.format 'jpg'
      content_type 'image/jpeg'
      body img.to_blob
    rescue StandardError => e
      STDERR.puts "SchedulePromo::generate4x6_3up_2x4(sched) error: #{e.class}: #{e.message}\n#{e.backtrace.join("\n")}" rescue nil
      content_type 'text/plain'
      status 500
      body "Failed to generate 3-up flyer: #{e.class}: #{e.message}\n\nBacktrace:\n#{e.backtrace.join("\n") }"
    end
  end

  post '/schedules/:id/image' do
    sched = ClassdefSchedule[params[:id]] or halt(404,'schedule not found')
    sched.image.update( :image => params[:image] ) if sched.image
    sched.update( :image => StoredImage.create( :image => params[:image] ) ) unless sched.image
    status 204; {}.to_json    
  end

  post '/schedules/:id/video' do
    sched = ClassdefSchedule[params[:id]] or halt(404,'schedule not found')
    sched.video.update( :image => params[:video] ) if sched.video
    sched.update( :video => StoredImage.create( :image => params[:video] ) ) unless sched.video
    status 204; {}.to_json
  end

  delete '/schedules/:id' do
    id = Integer(params[:id])         rescue halt(401, "ID Must Be Numeric" )
    sched = ClassdefSchedule[params[:id]] or halt(404, "Schedule Not Found" )
    Slack.website_scheduling("#{Customer[session[:customer_id]].name} changed the class schedule: \r\n removed #{sched.description_line} from the schedule")
    sched.destroy
    status 204
    {}.to_json
  end

  ###################### SCHEDULES #######################################
 
  get '/schedule_by_day/:day' do
    day = Time.parse(params[:day])
    ClassdefSchedule.get_all_occurrences(day,day+(3600*24)).to_json
  end 

  get '/:id/schedule' do
    id       = Integer(params[:id]) rescue halt(401, "ID Must Be Numeric")
    classdef = ClassDef[params[:id]]    or halt(404, 'Class Definition not found.')
    from = ( params[:from] or DateTime.now.beginning_of_day.to_time )
    to = ( params[:to] or Time.now.months_since(6) )
    JSON.generate classdef.get_full_occurrences(from, to)
  end

  get '/schedule/:start/:end' do
    items = []
    ClassdefSchedule.all.each do |sched|
      sched.get_occurrences(params[:start], params[:end]).each do |starttime|
        items << { 
          :day => Date.strptime(starttime.to_time.iso8601).to_s,
          :starttime => starttime,
          :endtime => sched.end_time,
          :title => sched.classdef.name,
          :classdef_id => sched.classdef.id,
          :sched_id => sched.id,
          :instructors => sched.teachers,
          :headcount => ClassOccurrence.get_headcount( sched.classdef.id, sched.teachers[0].id, starttime.to_time.iso8601 ),
          :capacity => sched.capacity
        }
      end
    end
    items = items.group_by { |x| x[:day] }
    arr = []
    items.each { |k,v| arr << { :day => k, :occurrences => v.sort_by { |x| x[:starttime] } } }
    JSON.generate arr.sort_by { |x| x[:day] }
  end

  post '/generate' do
    day = params[:day].nil? ? Date.today : Date.parse(params[:day])
    ClassdefSchedule.get_all_occurrences_with_exceptions_merged(day.to_s,(day+1).to_s).each do |occ|
      instructor_ids = occ[:instructors].to_a.map { |t| t[:id].to_i }.compact.uniq
      next if instructor_ids.empty?
      location_obj = occ[:location]
      location_id = if location_obj.respond_to?(:id)
        location_obj.id
      elsif location_obj.is_a?(Hash)
        location_obj[:id] || location_obj['id']
      else
        nil
      end
      ClassOccurrence.get(
        occ[:classdef_id],
        instructor_ids.first,
        Time.parse(occ[:starttime].to_s),
        location_id,
        occ[:sched_id],
        instructor_ids
      )
    end
    Calendar::get_day_events(day.to_s).each do |evt|
      res = GroupReservation.where( :gcal_event_id => evt[:gcal_id] ).first
      classdef_id = res && res.is_lesson ? 188 : nil
      instructor_id = (res && res.is_lesson && res.customer.staff) ? res.customer.staff.id : nil
      case evt[:location]
        when 'Loft-1F-Front (4)'
          ClassOccurrence.get( classdef_id || 173, instructor_id || 106, evt[:start].to_time, 2 )
        when 'Loft-1F-Back (8)'
          ClassOccurrence.get( classdef_id || 178, instructor_id || 106, evt[:start].to_time, 2 )
      end
    end
    status 204
    {}.to_json
  end

  ###################### OCCURRENCES #######################################

  get '/occurrences' do
    day = params[:day].nil? ? Date.today : Date.parse(params[:day])
    sheets = ClassOccurrence.where{ |o| (o.starttime >= day) & (o.starttime < day + 1)}.order(:starttime).all.map do |occ|
      {
        :id           => occ.id,
        :starttime    => occ.starttime.to_time.iso8601,
        :classdef     => occ.classdef.to_token,
        :teacher      => occ.teacher.to_token,
        :instructors  => occ.teacher_tokens,
        :reservations => occ.reservation_list,
        :location     => occ.location.try(:to_token)
      }
    end
    JSON.generate sheets
  end   

  post '/occurrences' do
    occurrence = ClassOccurrence.get(params['classdef_id'], params['staff_id'], params['starttime'], params['location_id'], params['classdef_schedule_id'] )
    occurrence.to_full_json
  end

  post '/occurrences/:id' do
    id = Integer(params[:id])        rescue halt(401, "ID Must Be Numeric")
    occurrence = ClassOccurrence[id]     or halt(404, "Occurrence Doesn't Exist")
    occurrence.update( :staff_id=>params[:staff_id], :classdef_id=>params[:classdef_id], :starttime=>params[:starttime], :location_id=>params[:location_id] )
    if ClassOccurrence.supports_staff_ids?
      occurrence.update(:staff_ids => [params[:staff_id].to_i])
    end
    occurrence.schedule_details_hash.to_json
  end

  delete '/occurrences/:id' do
    id = Integer(params[:id])        rescue halt(401, "ID Must Be Numeric")
    occurrence = ClassOccurrence[id]     or halt(404, "Occurrence Doesn't Exist")
    occurrence.reservations.count == 0   or halt(409, "Occurrence Still Has Reservations!")
    occurrence.delete
    status 204
    {}.to_json
  end

  get '/occurrences/:id/details' do
    id = Integer(params[:id])        rescue halt(404, "ID must be numeric")
    occurrence = ClassOccurrence[id]     or halt(404, "Occurrence Doesn't Exist")
    occurrence.schedule_details_hash.to_json
  end

  get '/occurrences/:id/reservations' do
    id = Integer(params[:id])        rescue halt(404, "ID must be numeric")
    occurrence = ClassOccurrence[id]     or halt(404, "Occurrence Doesn't Exist")
    occurrence.reservation_list.to_json
  end

  get '/occurrences/:id/frequent_flyers' do
    id = Integer(params[:id])        rescue halt(404, "ID must be numeric")
    occurrence = ClassOccurrence[id]     or halt(404, "Occurrence Doesn't Exist")
    occurrence.classdef.frequent_flyers.to_json
  end

  ###################### OCCURRENCES #######################################

  ######################### RESERVATIONS ##########################
  
  post '/reservation' do
    custy_id   = Integer(params[:customer_id])   rescue halt(400, "Customer ID Must Be Numeric")
    custy      = Customer[ custy_id ]                or halt(404, "Customer Doesn't Exist")
    
    occurrence = ClassOccurrence.get(params[:classdef_id], params[:staff_id], params[:starttime], params[:location_id]) 
    !occurrence.nil?                                 or halt(409, "Trouble Getting Class Occurrence")
    !occurrence.full?                                or halt(409, "Class is Full")
    !occurrence.has_reservation_for? custy_id        or halt(409, "This Person is Already Checked In") 

    message = "#{custy.name} Registered for #{ClassDef[params[:classdef_id]].name} with #{Staff[params[:staff_id]].name} on #{params[:starttime]}"    
    reservation = {}

    !params[:transaction_type].nil?                  or halt(400, "Transaction Type Must Be Specified")

    case params[:transaction_type]
    when "teacher_pass"
      msg = "1Hr Lesson with #{custy.to_list_string} on #{occurrence.starttime}"
      occurrence.teacher.customer.use_class_pass(msg) { reservation = occurrence.make_reservation( params[:customer_id] )} or halt 400
    when "class_pass"
      custy.use_class_pass(message, params[:pass_price] || 1) { reservation = occurrence.make_reservation( params[:customer_id] ) } or halt 400
    when "membership"
      custy.use_membership(message) { reservation = occurrence.make_reservation( params[:customer_id] ) } or halt 400
    when "payment"
      reservation = occurrence.make_reservation( params[:customer_id] ) or halt 400
      CustomerPayment[params[:payment_id]].update( :class_reservation_id => reservation.id )
    when "free"
      reservation = occurrence.make_reservation( params[:customer_id] ) or halt 400
    end

    Slack.website_purchases(reservation.summary)
    status 201
    reservation.to_json
  end

  post '/reservations' do
    custy_id   = Integer(params[:customer_id])   rescue halt(400, "Customer ID Must Be Numeric")
    occ_id     = Integer(params[:occurrence_id]) rescue halt(400, "Occurrence ID Must Be Numeric")
    custy      = Customer[ custy_id ]                or halt(404, "Customer Doesn't Exist")
    occurrence = ClassOccurrence[ occ_id ]           or halt(404, "Occurrence Doesn't Exist")
    !occurrence.full?                                or halt(409, "Class is Full")
    !occurrence.has_reservation_for? custy_id        or halt(409, "This Person is Already Checked In") 
    !params[:transaction_type].nil?                  or halt(400, "Transaction Type Must Be Specified")

    message = "#{custy.name} Registered for #{occurrence.description}"
    reservation = {} 

    case params[:transaction_type]
    when "teacher_pass"
      msg = "1Hr Lesson with #{custy.to_list_string} on #{occurrence.starttime}"
      occurrence.teacher.customer.use_class_pass(msg) { reservation = occurrence.make_reservation( params[:customer_id] ) } or halt(400, "Trouble Using Teacher Pass")
    when "class_pass"
      custy.use_class_pass(message) { reservation = occurrence.make_reservation( params[:customer_id] ) } or halt(400, "Trouble Using Class Pass" )
    when "membership"
      custy.use_membership(message) { reservation = occurrence.make_reservation( params[:customer_id] ) } or halt(400, "Trouble Using Membership" )
    when "payment"
      reservation = occurrence.make_reservation( params[:customer_id] )                                   or halt(400, "Trouble Making Reservation" )
      CustomerPayment[params[:payment_id]].update( :class_reservation_id => reservation.id )
    when "free"
      reservation = occurrence.make_reservation( params[:customer_id] )                                   or halt(400, "Trouble Making Reservation" )
    end

    Slack.website_purchases(reservation.summary)
    status 201
    reservation.to_json
  end

  post '/reservations/exists' do
    custy_id   = Integer(params[:customer_id])   rescue halt(400, "Customer ID Must Be Numeric")
    custy      = Customer[ custy_id ]                or halt(404, "Customer Doesn't Exist")
    occurrence = ClassOccurrence.get(params[:classdef_id], params[:staff_id], params[:starttime], params[:location_id]) 
    !occurrence.nil?                                 or halt(409, "Trouble Getting Class Occurrence")
    JSON.generate(occurrence.has_reservation_for? custy_id)
  end

  delete '/reservations/:id' do
    res = ClassReservation[params[:id]] or halt 404
    res.cancel(params[:to_passes])
    status 204
    {}.to_json
  end

  post '/reservations/:id/checkin' do
    reservation = ClassReservation[params[:id]]
    halt 400 if reservation.nil?
    reservation.check_in
    reservation.to_json
  end

  ######################### RESERVATIONS ##########################

  ######################### EXCEPTIONS ############################

  post '/exceptions' do
    excep = ClassException.find_or_create( classdef_id: params[:classdef_id], original_starttime: params[:original_starttime] ) 
    teacher_id = ( params[:teacher_id].to_i == 0 ? nil : params[:teacher_id].to_i )
    excep.update( :teacher_id => teacher_id, :starttime => params[:starttime], :endtime => params[:endtime], :cancelled => params[:cancelled], :hidden => params[:hidden])
    Slack.website_scheduling(excep.description)
    excep.to_json
  end

  delete '/exceptions/:id' do
    excep = ClassException[params[:id]] or halt(404,'Class Exception Not Found')
    excep.delete
    {}.to_json
  end

  ######################### EXCEPTIONS ############################

  ########################## LOCATIONS ############################

  get '/locations' do
    Location.all.to_json
  end

  ########################## LOCATIONS ############################

  error do
    Slack.err( 'Class Models Error', env['sinatra.error'] )
    'An Error Occurred.'
  end

end
