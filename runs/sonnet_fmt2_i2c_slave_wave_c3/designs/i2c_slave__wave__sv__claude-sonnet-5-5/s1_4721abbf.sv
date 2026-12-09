module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        P_IGN   = 3'd0,
        P_ADDR  = 3'd1,
        P_WPTR  = 3'd2,
        P_WDATA = 3'd3,
        P_RD    = 3'd4
    } phase_t;

    phase_t phase;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_c, sda_c;

    logic [3:0] cnt;
    logic [7:0] sh;
    logic [7:0] txr;
    logic [7:0] ptr;
    logic       master_ack;
    logic       addr_pulse;

    logic start_ev, stop_ev, rise_ev, fall_ev;
    always_comb begin
        start_ev = scl_f & sda_p & ~sda_f;
        stop_ev  = scl_f & ~sda_p & sda_f;
        rise_ev  = scl_f & ~scl_p;
        fall_ev  = ~scl_f & scl_p;
    end

    logic [7:0] tx_val;
    always_comb begin
        case (ptr)
            8'd0:    tx_val = reg0_o;
            8'd1:    tx_val = reg1_o;
            8'd2:    tx_val = reg2_o;
            8'd3:    tx_val = reg3_o;
            8'd4:    tx_val = reg4_i;
            8'd5:    tx_val = reg5_i;
            8'd6:    tx_val = reg6_i;
            8'd7:    tx_val = reg7_i;
            default: tx_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1; scl_f <= 1'b1; scl_p <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1; sda_f <= 1'b1; sda_p <= 1'b1;
            scl_c <= 3'd0; sda_c <= 3'd0;
            cnt <= 4'd0;
            sh <= 8'h00;
            txr <= 8'h00;
            ptr <= 8'h00;
            master_ack <= 1'b0;
            addr_pulse <= 1'b0;
            phase <= P_IGN;
            sda_o <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            // synchronizers
            scl_s1 <= scl; scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_p <= scl_f;
            sda_p <= sda_f;

            // glitch filters: need 6 consecutive differing samples
            if (scl_s2 == scl_f) scl_c <= 3'd0;
            else if (scl_c == 3'd5) begin scl_c <= 3'd0; scl_f <= scl_s2; end
            else scl_c <= scl_c + 3'd1;

            if (sda_s2 == sda_f) sda_c <= 3'd0;
            else if (sda_c == 3'd5) begin sda_c <= 3'd0; sda_f <= sda_s2; end
            else sda_c <= sda_c + 3'd1;

            // protocol
            if (start_ev) begin
                phase <= P_ADDR;
                cnt <= 4'd0;
                sda_o <= 1'b1;
                addr_pulse <= 1'b0;
            end else if (stop_ev) begin
                phase <= P_IGN;
                cnt <= 4'd0;
                sda_o <= 1'b1;
                addr_pulse <= 1'b0;
            end else if (rise_ev) begin
                if (cnt < 4'd8) begin
                    sh <= {sh[6:0], sda_f};
                    cnt <= cnt + 4'd1;
                    if (phase == P_RD && cnt == 4'd7) ptr <= ptr + 8'd1;
                end else if (cnt == 4'd8) begin
                    cnt <= 4'd9;
                    if (phase == P_RD && !addr_pulse) master_ack <= ~sda_f;
                end
            end else if (fall_ev) begin
                if (cnt == 4'd8) begin
                    case (phase)
                        P_ADDR: begin
                            if (sh[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                phase <= sh[0] ? P_RD : P_WPTR;
                                addr_pulse <= 1'b1;
                                master_ack <= 1'b1;
                            end else begin
                                phase <= P_IGN;
                            end
                        end
                        P_WPTR: begin
                            ptr <= sh;
                            phase <= P_WDATA;
                            sda_o <= 1'b0;
                        end
                        P_WDATA: begin
                            case (ptr)
                                8'd0: reg0_o <= sh;
                                8'd1: reg1_o <= sh;
                                8'd2: reg2_o <= sh;
                                8'd3: reg3_o <= sh;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                            sda_o <= 1'b0;
                        end
                        P_RD: begin
                            sda_o <= 1'b1;
                        end
                        default: ;
                    endcase
                end else if (cnt == 4'd9) begin
                    cnt <= 4'd0;
                    addr_pulse <= 1'b0;
                    sda_o <= 1'b1;
                    if (phase == P_RD) begin
                        if (master_ack) begin
                            txr <= tx_val;
                            sda_o <= tx_val[7];
                        end else begin
                            phase <= P_IGN;
                        end
                    end
                end else if (cnt != 4'd0 && phase == P_RD) begin
                    sda_o <= txr[~cnt[2:0]];
                end
            end
        end
    end

endmodule
