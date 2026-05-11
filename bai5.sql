USE RikkeiClinicDB;

DELIMITER //
CREATE PROCEDURE FindEmptyBed(IN p_dept_id INT, OUT p_bed_id INT)
BEGIN
    -- Tìm 1 giường trống thuộc khoa được yêu cầu
    SELECT bed_id INTO p_bed_id
    FROM Beds
    WHERE dept_id = p_dept_id AND patient_id IS NULL
    LIMIT 1;
END //
DELIMITER ;


-- 2. MODULE CHÍNH: XỬ LÍ NHẬP VIỆN 

DELIMITER //
CREATE PROCEDURE EmergencyAdmission(
    IN p_patient_id INT,
    IN p_doctor_id INT,
    IN p_dept_id INT,
    IN p_appointment_date DATETIME,
    OUT p_status_message VARCHAR(100)
)
BEGIN
    DECLARE v_is_admitted INT DEFAULT 0;
    DECLARE v_found_bed_id INT DEFAULT NULL;
    DECLARE v_new_apt_id INT;

    -- Đứt cáp, sập server -> Auto Rollback cứu dữ liệu
    DECLARE EXIT HANDLER FOR SQLEXCEPTION 
    BEGIN
        ROLLBACK;
        SET p_status_message = 'Lỗi hệ thống: Giao dịch bị hoàn tác';
    END;

    -- Chốt chặn 1: Bệnh nhân đã có giường chưa?
    SELECT COUNT(*) INTO v_is_admitted FROM Beds WHERE patient_id = p_patient_id;

    IF v_is_admitted > 0 THEN
        SET p_status_message = 'Từ chối: Bệnh nhân đang lưu trú';
    ELSE
        -- Gọi module phụ để "hứng" mã giường trống
        CALL FindEmptyBed(p_dept_id, v_found_bed_id);

        -- Chốt chặn 2: Hết giường hoặc Khoa không tồn tại
        IF v_found_bed_id IS NULL THEN
            SET p_status_message = 'Từ chối: Khoa hiện đã hết giường';
        ELSE
            -- Lọt qua hết validation thì mở Transaction an toàn
            START TRANSACTION;
                
                -- Auto-generate ID lịch khám mới 
                SELECT IFNULL(MAX(appointment_id), 0) + 1 INTO v_new_apt_id FROM Appointments;

                -- Thao tác 1: Tạo lịch khám
                INSERT INTO Appointments (appointment_id, patient_id, doctor_id, appointment_date, status)
                VALUES (v_new_apt_id, p_patient_id, p_doctor_id, p_appointment_date, 'Pending');

                -- Thao tác 2: Gán giường bệnh
                UPDATE Beds 
                SET patient_id = p_patient_id 
                WHERE bed_id = v_found_bed_id;

            COMMIT;
            SET p_status_message = CONCAT('Thành công: Đã xếp vào giường số ', v_found_bed_id);
        END IF;
    END IF;
END //
DELIMITER ;

-- 3. KỊCH BẢN KIỂM THỬ 
-- Kịch bản 1: Bẫy bệnh nhân đang nội trú 
CALL EmergencyAdmission(1, 102, 2, '2026-06-15 08:00:00', @kq);
SELECT @kq AS KichBan_1;
-- Kịch bản 2: Bẫy hết giường trống 
CALL EmergencyAdmission(3, 101, 1, '2026-06-15 08:00:00', @kq);
SELECT @kq AS KichBan_2;
-- Kịch bản 3: Chuyển vào Khoa không tồn tại
CALL EmergencyAdmission(3, 101, 99, '2026-06-15 08:00:00', @kq);
SELECT @kq AS KichBan_3;
-- Kịch bản 4: Nhập viện thành công 
CALL EmergencyAdmission(3, 102, 2, '2026-06-15 09:00:00', @kq);
SELECT @kq AS KichBan_4;

/*
Thiết kế Giao tiếp (I/O):

Master Procedure: Nhận tham số IN (thông tin bệnh nhân, bác sĩ, khoa). Trả về OUT (chuỗi thông báo trạng thái).
Sub Procedure: Nhận IN (mã khoa), trả về OUT (mã giường trống).
Flowchart logic: Check bệnh nhân đang nội trú -> (Nếu KHÔNG) -> Gọi Sub Procedure tìm giường -> (Nếu CÓ giường) -> 
Mở START TRANSACTION -> Tạo lịch khám + Gán giường -> COMMIT (hoặc ROLLBACK nếu có lỗi).
*/