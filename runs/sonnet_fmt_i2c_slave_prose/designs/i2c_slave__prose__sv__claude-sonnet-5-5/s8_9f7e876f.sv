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
        IGN      = 3'd0,
        ADDR     = 3'd1,
        RXB      = 3'd2,
        ACK_SET  = 3'd3,
        ACK_HOLD = 3'd4,
        TX       = 3'd5,
        RACK     = 3'd6,
        RACK2    = 3'd7
    } state_t;

    state_t st;

    // input synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_c, sda_c;

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & scl_p & sda_p & ~sda_f;
    assign stop_c   = scl_f & scl_p & ~sda_p & sda_f;

    logic [7:0] ptr, shreg, txsh;
    logic [2:0] cnt;
    logic       rw, have_ptr;

    logic [7:0] rbyte;
    assign rbyte = {shreg[6:0], sda_f};

    logic [7:0] rdata;
    always_comb begin
        rdata = 8'h00;
        if (ptr[7:3] == 5'd0) begin
            case (ptr[2:0])
                3'd0: rdata = reg0_o;
                3'd1: rdata = reg1_o;
                3'd2: rdata = reg2_o;
                3'd3: rdata = reg3_o;
                3'd4: rdata = reg4_i;
                3'd5: rdata = reg5_i;
                3'd6: rdata = reg6_i;
                default: rdata = reg7_i;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_p  <= 1'b1; sda_p  <= 1'b1;
            scl_c  <= 3'd0; sda_c  <= 3'd0;
            st     <= IGN;
            sda_o  <= 1'b1;
            cnt    <= 3'd0;
            rw     <= 1'b0;
            have_ptr <= 1'b0;
            ptr    <= 8'h00;
            shreg  <= 8'h00;
            txsh   <= 8'h00;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            // synchronizers
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;

            // glitch filters: need 5 consecutive differing samples
            if (scl_s2 != scl_f) begin
                if (scl_c == 3'd4) begin
                    scl_f <= scl_s2;
                    scl_c <= 3'd0;
                end else scl_c <= scl_c + 3'd1;
            end else scl_c <= 3'd0;

            if (sda_s2 != sda_f) begin
                if (sda_c == 3'd4) begin
                    sda_f <= sda_s2;
                    sda_c <= 3'd0;
                end else sda_c <= sda_c + 3'd1;
            end else sda_c <= 3'd0;

            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                st  <= ADDR;
                cnt <= 3'd0;
            end else if (stop_c) begin
                st <= IGN;
            end else if (scl_rise) begin
                case (st)
                    ADDR, RXB: begin
                        shreg <= rbyte;
                        if (cnt == 3'd7) begin
                            cnt <= 3'd0;
                            if (st == ADDR) begin
                                if (rbyte[7:1] == 7'h3C) begin
                                    rw       <= rbyte[0];
                                    have_ptr <= 1'b0;
                                    st       <= ACK_SET;
                                end else begin
                                    st <= IGN;
                                end
                            end else begin
                                if (!have_ptr) begin
                                    ptr      <= rbyte;
                                    have_ptr <= 1'b1;
                                end else begin
                                    if (ptr[7:2] == 6'd0) begin
                                        case (ptr[1:0])
                                            2'd0: reg0_o <= rbyte;
                                            2'd1: reg1_o <= rbyte;
                                            2'd2: reg2_o <= rbyte;
                                            default: reg3_o <= rbyte;
                                        endcase
                                    end
                                    ptr <= ptr + 8'd1;
                                end
                                st <= ACK_SET;
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                    RACK: begin
                        if (sda_f) st <= IGN;
                        else       st <= RACK2;
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (st)
                    ACK_SET: begin
                        sda_o <= 1'b0;
                        st    <= ACK_HOLD;
                    end
                    ACK_HOLD: begin
                        cnt <= 3'd0;
                        if (rw) begin
                            txsh  <= rdata;
                            sda_o <= rdata[7];
                            ptr   <= ptr + 8'd1;
                            st    <= TX;
                        end else begin
                            sda_o <= 1'b1;
                            st    <= RXB;
                        end
                    end
                    RACK2: begin
                        cnt   <= 3'd0;
                        txsh  <= rdata;
                        sda_o <= rdata[7];
                        ptr   <= ptr + 8'd1;
                        st    <= TX;
                    end
                    TX: begin
                        if (cnt == 3'd7) begin
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            st    <= RACK;
                        end else begin
                            sda_o <= txsh[6];
                            txsh  <= {txsh[6:0], 1'b0};
                            cnt   <= cnt + 3'd1;
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
