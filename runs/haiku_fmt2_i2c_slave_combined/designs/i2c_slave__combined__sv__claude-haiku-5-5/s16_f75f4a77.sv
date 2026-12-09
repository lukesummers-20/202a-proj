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

    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_AACK,
        S_AACK2,
        S_WBYTE,
        S_WACK,
        S_WACK2,
        S_RBYTE,
        S_RACK
    } state_t;

    state_t state;

    // ---------------- input synchronizer and glitch filter ----------------
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic scl_prev, sda_prev;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            // a change is accepted only after 5 consecutive differing samples
            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end

            scl_prev <= scl_f;
            sda_prev <= sda_f;
        end
    end

    // ---------------- event detection ----------------
    logic scl_rise, scl_fall, start_c, stop_c;

    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        start_c  = sda_prev & ~sda_f & scl_f;
        stop_c   = ~sda_prev & sda_f & scl_f;
    end

    // ---------------- registers ----------------
    logic [7:0] ptr;
    logic [7:0] sh;      // shift register for received bits
    logic [7:0] shreg;   // shift register for transmitted bits
    logic [3:0] cnt;
    logic       dir;     // 0 = write, 1 = read
    logic       wfirst;  // next written byte is the pointer byte
    logic [7:0] wbyte;
    logic [7:0] rd;      // read value of register selected by ptr

    always_comb begin
        wbyte = {sh[6:0], sda_f};
        case (ptr)
            8'd0:    rd = reg0_o;
            8'd1:    rd = reg1_o;
            8'd2:    rd = reg2_o;
            8'd3:    rd = reg3_o;
            8'd4:    rd = reg4_i;
            8'd5:    rd = reg5_i;
            8'd6:    rd = reg6_i;
            8'd7:    rd = reg7_i;
            default: rd = 8'h00;
        endcase
    end

    // ---------------- bus state machine ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            ptr    <= 8'd0;
            sh     <= 8'd0;
            shreg  <= 8'd0;
            cnt    <= 4'd0;
            dir    <= 1'b0;
            wfirst <= 1'b0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_c) begin
            state <= S_ADDR;
            cnt   <= 4'd0;
            sda_o <= 1'b1;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore the bus until the next START
                end

                S_ADDR: begin
                    if (scl_rise) begin
                        sh <= {sh[6:0], sda_f};
                        if (cnt == 4'd7) begin
                            cnt   <= 4'd0;
                            state <= S_AACK;
                        end else begin
                            cnt <= cnt + 4'd1;
                        end
                    end
                end

                S_AACK: begin
                    if (scl_fall) begin
                        if (sh[7:1] == 7'h3C) begin
                            sda_o <= 1'b0;
                            dir   <= sh[0];
                            state <= S_AACK2;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                S_AACK2: begin
                    if (scl_fall) begin
                        if (dir) begin
                            // read transfer: send first bit of the register
                            sda_o  <= rd[7];
                            shreg  <= {rd[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            cnt    <= 4'd1;
                            state  <= S_RBYTE;
                        end else begin
                            // write transfer: release, then receive bytes
                            sda_o  <= 1'b1;
                            cnt    <= 4'd0;
                            wfirst <= 1'b1;
                            state  <= S_WBYTE;
                        end
                    end
                end

                S_WBYTE: begin
                    if (scl_rise) begin
                        sh <= {sh[6:0], sda_f};
                        if (cnt == 4'd7) begin
                            cnt   <= 4'd0;
                            state <= S_WACK;
                            if (wfirst) begin
                                ptr <= wbyte;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= wbyte;
                                    8'd1: reg1_o <= wbyte;
                                    8'd2: reg2_o <= wbyte;
                                    8'd3: reg3_o <= wbyte;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                            wfirst <= 1'b0;
                        end else begin
                            cnt <= cnt + 4'd1;
                        end
                    end
                end

                S_WACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_WACK2;
                    end
                end

                S_WACK2: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= S_WBYTE;
                    end
                end

                S_RBYTE: begin
                    if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_RACK;
                        end else begin
                            sda_o <= shreg[7];
                            shreg <= {shreg[6:0], 1'b0};
                            cnt   <= cnt + 4'd1;
                        end
                    end
                end

                S_RACK: begin
                    if (scl_rise) begin
                        if (!sda_f) begin
                            // master acknowledges: send next byte
                            shreg <= rd;
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
                            state <= S_RBYTE;
                        end else begin
                            // master does not acknowledge: send nothing more
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
