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

    // ---------------- input synchronisation + glitch filter ----------------
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_p  <= 1'b1; sda_p  <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;  scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end
            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & scl_p & sda_p & ~sda_f;
    assign stop_c   = scl_f & scl_p & ~sda_p & sda_f;

    // ---------------- protocol state ----------------
    typedef enum logic [2:0] {
        S_IDLE  = 3'd0,
        S_ADDR  = 3'd1,
        S_PTR   = 3'd2,
        S_WDATA = 3'd3,
        S_RDATA = 3'd4
    } mode_t;

    mode_t mode;
    logic [3:0] bitcnt;
    logic [7:0] shift;
    logic [7:0] txs;
    logic [7:0] ptr;
    logic       dir;
    logic       nack;

    logic [7:0] byte_n;
    assign byte_n = {shift[6:0], sda_f};

    logic [7:0] rdbyte;
    always_comb begin
        rdbyte = 8'h00;
        if (ptr[7:3] == 5'd0) begin
            case (ptr[2:0])
                3'd0: rdbyte = reg0_o;
                3'd1: rdbyte = reg1_o;
                3'd2: rdbyte = reg2_o;
                3'd3: rdbyte = reg3_o;
                3'd4: rdbyte = reg4_i;
                3'd5: rdbyte = reg5_i;
                3'd6: rdbyte = reg6_i;
                default: rdbyte = reg7_i;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            mode   <= S_IDLE;
            bitcnt <= 4'd0;
            shift  <= 8'd0;
            txs    <= 8'd0;
            ptr    <= 8'd0;
            dir    <= 1'b0;
            nack   <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            // ---- rising edge of scl ----
            if (scl_rise && mode != S_IDLE) begin
                if (bitcnt < 4'd8) begin
                    if (mode != S_RDATA) shift <= byte_n;
                    if (bitcnt == 4'd7) begin
                        case (mode)
                            S_ADDR: begin
                                if (byte_n[7:1] == 7'h3C) dir <= byte_n[0];
                                else mode <= S_IDLE;
                            end
                            S_PTR: ptr <= byte_n;
                            S_WDATA: begin
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: reg0_o <= byte_n;
                                        2'd1: reg1_o <= byte_n;
                                        2'd2: reg2_o <= byte_n;
                                        default: reg3_o <= byte_n;
                                    endcase
                                end
                                ptr <= ptr + 8'd1;
                            end
                            S_RDATA: ptr <= ptr + 8'd1;
                            default: ;
                        endcase
                    end
                    bitcnt <= bitcnt + 4'd1;
                end else if (bitcnt == 4'd8) begin
                    if (mode == S_RDATA) nack <= sda_f;
                    bitcnt <= 4'd9;
                end
            end

            // ---- falling edge of scl ----
            if (scl_fall && mode != S_IDLE) begin
                if (bitcnt >= 4'd1 && bitcnt <= 4'd7) begin
                    if (mode == S_RDATA) begin
                        sda_o <= txs[6];
                        txs   <= {txs[6:0], 1'b0};
                    end
                end else if (bitcnt == 4'd8) begin
                    if (mode == S_RDATA) sda_o <= 1'b1;
                    else                 sda_o <= 1'b0;
                end else if (bitcnt == 4'd9) begin
                    bitcnt <= 4'd0;
                    sda_o  <= 1'b1;
                    case (mode)
                        S_ADDR: begin
                            if (dir) begin
                                mode  <= S_RDATA;
                                txs   <= rdbyte;
                                sda_o <= rdbyte[7];
                            end else begin
                                mode <= S_PTR;
                            end
                        end
                        S_PTR: mode <= S_WDATA;
                        S_RDATA: begin
                            if (!nack) begin
                                txs   <= rdbyte;
                                sda_o <= rdbyte[7];
                            end else begin
                                mode <= S_IDLE;
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // ---- START / STOP override ----
            if (start_c) begin
                mode   <= S_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
                nack   <= 1'b0;
            end else if (stop_c) begin
                mode   <= S_IDLE;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end
        end
    end

endmodule
